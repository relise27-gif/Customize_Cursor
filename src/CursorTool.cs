// ============================================================================
//  CustomizeCursor - 윈도우 마우스 커서 크기/색상 조절기
// ----------------------------------------------------------------------------
//  검증으로 확인된 사실 (Windows 10 Home 25H2 / build 26200):
//    - 레지스트리 CursorBaseSize 를 바꾸고 SPI_SETCURSORS 를 호출해도
//      화면 크기는 바뀌지 않는다. 로그온 시점에만 적용된다.
//    - LoadImage(파일, 원하는 픽셀 크기) + SetSystemCursor 는 즉시 반영된다.
//    - 그래서 이 프로그램은 레지스트리를 건드리지 않고 SetSystemCursor 만 쓴다.
//    - SetSystemCursor 로 바꾼 커서는 로그오프하면 사라진다. 그래서 '윈도우
//      시작 시 자동 적용' 옵션이 Run 레지스트리에 /apply 를 등록한다.
//
//  C# 5 문법만 사용한다. 윈도우에 기본 포함된 csc.exe 로 빌드하기 위해서다
//  (문자열 보간, null 조건 연산자, expression-bodied member 등 사용 금지).
// ============================================================================
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;
using Microsoft.Win32;

namespace CustomizeCursor
{
    // ---------------------------------------------------------------- Native
    internal static class Native
    {
        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        internal static extern IntPtr LoadImage(IntPtr hinst, string name, uint type,
                                                int cx, int cy, uint fuLoad);

        [DllImport("user32.dll", SetLastError = true)]
        internal static extern bool SetSystemCursor(IntPtr hcur, uint id);

        [DllImport("user32.dll", SetLastError = true)]
        internal static extern bool SystemParametersInfo(uint action, uint uiParam,
                                                         IntPtr pvParam, uint winIni);

        internal const uint IMAGE_CURSOR    = 2;
        internal const uint LR_LOADFROMFILE = 0x0010;
        internal const uint SPI_SETCURSORS  = 0x0057;
        // SPIF_UPDATEINIFILE(0x01) 을 같이 넘기면 반환값이 False 로 오면서도
        // 커서 갱신은 수행된다. 혼란만 주므로 SPIF_SENDCHANGE 만 쓴다.
        internal const uint SPIF_SENDCHANGE = 0x02;

        internal const uint OCR_NORMAL = 32512;
    }

    // ------------------------------------------------------------ 커서 목록
    internal sealed class CursorSlot
    {
        public readonly string RegistryName;   // HKCU\Control Panel\Cursors 의 값 이름
        public readonly uint SystemId;         // SetSystemCursor 의 OCR_* 값

        public CursorSlot(string registryName, uint systemId)
        {
            RegistryName = registryName;
            SystemId = systemId;
        }

        // 화살표는 색상까지 바꾸므로 따로 다룬다. 나머지는 크기만 조절한다.
        public static readonly CursorSlot Arrow = new CursorSlot("Arrow", Native.OCR_NORMAL);

        public static readonly CursorSlot[] Others = new CursorSlot[]
        {
            new CursorSlot("IBeam",       32513),
            new CursorSlot("Wait",        32514),
            new CursorSlot("Crosshair",   32515),
            new CursorSlot("UpArrow",     32516),
            new CursorSlot("SizeNWSE",    32642),
            new CursorSlot("SizeNESW",    32643),
            new CursorSlot("SizeWE",      32644),
            new CursorSlot("SizeNS",      32645),
            new CursorSlot("SizeAll",     32646),
            new CursorSlot("No",          32648),
            new CursorSlot("Hand",        32649),
            new CursorSlot("AppStarting", 32650),
            new CursorSlot("Help",        32651)
        };
    }

    // ------------------------------------------------------------ 화살표 그리기
    internal static class ArrowRenderer
    {
        // 높이 20 기준 격자에서의 화살표 다각형. 이 비율로 어떤 크기든 그린다.
        private static readonly PointF[] Shape = new PointF[]
        {
            new PointF(0.0f,  0.0f),
            new PointF(0.0f, 16.8f),
            new PointF(4.0f, 13.0f),
            new PointF(6.6f, 19.6f),
            new PointF(9.4f, 18.4f),
            new PointF(6.9f, 12.0f),
            new PointF(11.4f, 12.0f)
        };
        private const float RefHeight = 20.0f;

        // 배경 위에서 잘 보이도록 채움색의 밝기에 따라 테두리 색을 뒤집는다.
        internal static Color OutlineFor(Color fill)
        {
            double lum = (0.299 * fill.R + 0.587 * fill.G + 0.114 * fill.B) / 255.0;
            if (lum > 0.55) { return Color.Black; }
            return Color.White;
        }

        private static float PenWidthFor(int size)
        {
            return Math.Max(1.0f, size / 16.0f);
        }

        // 테두리가 잘리지 않도록 도형을 펜 굵기의 절반만큼 밀어서 그린다.
        // 그만큼 화살표 끝점도 이동하므로 핫스팟을 같이 옮겨야 클릭 지점이 맞는다.
        internal static int HotspotFor(int size)
        {
            return (int)Math.Round(PenWidthFor(size) / 2.0f);
        }

        internal static Bitmap Render(int size, Color fill)
        {
            Color outline = OutlineFor(fill);
            Bitmap bmp = new Bitmap(size, size, PixelFormat.Format32bppArgb);
            float penWidth = PenWidthFor(size);
            float scale = (size - penWidth) / RefHeight;

            using (Graphics g = Graphics.FromImage(bmp))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.Clear(Color.Transparent);

                PointF[] pts = new PointF[Shape.Length];
                for (int i = 0; i < Shape.Length; i++)
                {
                    // 테두리가 비트맵 밖으로 잘리지 않도록 펜 굵기의 절반만큼 민다.
                    pts[i] = new PointF(Shape[i].X * scale + penWidth / 2.0f,
                                        Shape[i].Y * scale + penWidth / 2.0f);
                }

                using (GraphicsPath path = new GraphicsPath())
                {
                    path.AddPolygon(pts);
                    using (SolidBrush brush = new SolidBrush(fill))
                    {
                        g.FillPath(brush, path);
                    }
                    using (Pen pen = new Pen(outline, penWidth))
                    {
                        pen.LineJoin = LineJoin.Miter;
                        pen.MiterLimit = 4.0f;
                        g.DrawPath(pen, path);
                    }
                }
            }
            return bmp;
        }
    }

    // ------------------------------------------------------------ .cur 파일 생성
    // 32비트 알파 채널을 가진 커서 파일을 직접 만든다. 이렇게 만든 파일을
    // LoadImage 로 읽어 올리는 경로는 검증 단계에서 동작이 확인된 방식이다.
    internal static class CursorFile
    {
        internal static byte[] Build(Bitmap bmp, int hotX, int hotY)
        {
            int w = bmp.Width;
            int h = bmp.Height;
            int xorStride = w * 4;
            int xorSize = xorStride * h;
            int andStride = ((w + 31) / 32) * 4;      // 1bpp, 4바이트 정렬
            int andSize = andStride * h;
            int imageSize = 40 + xorSize + andSize;

            MemoryStream ms = new MemoryStream(imageSize + 22);
            BinaryWriter bw = new BinaryWriter(ms);

            // ICONDIR
            bw.Write((ushort)0);          // 예약
            bw.Write((ushort)2);          // 2 = 커서
            bw.Write((ushort)1);          // 이미지 1개

            // ICONDIRENTRY - 256 은 0 으로 적는 규칙이다
            bw.Write((byte)(w >= 256 ? 0 : w));
            bw.Write((byte)(h >= 256 ? 0 : h));
            bw.Write((byte)0);            // 팔레트 색 수
            bw.Write((byte)0);            // 예약
            bw.Write((ushort)hotX);       // 커서에서는 이 자리가 핫스팟 X
            bw.Write((ushort)hotY);       // 핫스팟 Y
            bw.Write((uint)imageSize);
            bw.Write((uint)22);           // 이미지 시작 위치 = 6 + 16

            // BITMAPINFOHEADER - 높이는 XOR + AND 를 합쳐 2배로 적는다
            bw.Write((uint)40);
            bw.Write((int)w);
            bw.Write((int)(h * 2));
            bw.Write((ushort)1);
            bw.Write((ushort)32);
            bw.Write((uint)0);            // BI_RGB
            bw.Write((uint)(xorSize + andSize));
            bw.Write((int)0);
            bw.Write((int)0);
            bw.Write((uint)0);
            bw.Write((uint)0);

            // XOR 픽셀 - BGRA, 아래에서 위로
            BitmapData data = bmp.LockBits(new Rectangle(0, 0, w, h),
                                           ImageLockMode.ReadOnly,
                                           PixelFormat.Format32bppArgb);
            try
            {
                byte[] row = new byte[xorStride];
                for (int y = h - 1; y >= 0; y--)
                {
                    IntPtr src = new IntPtr(data.Scan0.ToInt64() + (long)y * data.Stride);
                    Marshal.Copy(src, row, 0, xorStride);
                    bw.Write(row);
                }
            }
            finally
            {
                bmp.UnlockBits(data);
            }

            // AND 마스크는 전부 0. 투명도는 알파 채널이 담당한다.
            bw.Write(new byte[andSize]);

            bw.Flush();
            return ms.ToArray();
        }
    }

    // ------------------------------------------------------------ 적용/복구
    internal static class CursorApplier
    {
        /// <summary>폴더를 만들지 않고 경로만 돌려준다.</summary>
        internal static string DataDirPath
        {
            get
            {
                return Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    "CustomizeCursor");
            }
        }

        /// <summary>없으면 만들고 경로를 돌려준다.</summary>
        internal static string DataDir
        {
            get
            {
                string dir = DataDirPath;
                if (!Directory.Exists(dir)) { Directory.CreateDirectory(dir); }
                return dir;
            }
        }

        // HKCU\Control Panel\Cursors 에서 커서 파일 경로를 읽는다.
        // REG_EXPAND_SZ 는 GetValue 가 알아서 펼쳐준다.
        private static string ReadCursorPath(string name)
        {
            object v = Registry.GetValue(@"HKEY_CURRENT_USER\Control Panel\Cursors", name, null);
            if (v == null) { return null; }
            string s = v as string;
            if (string.IsNullOrEmpty(s)) { return null; }
            if (!File.Exists(s)) { return null; }
            return s;
        }

        private static bool SetFromFile(string path, int size, uint systemId)
        {
            if (string.IsNullOrEmpty(path)) { return false; }

            IntPtr h = Native.LoadImage(IntPtr.Zero, path, Native.IMAGE_CURSOR,
                                        size, size, Native.LR_LOADFROMFILE);
            if (h == IntPtr.Zero)
            {
                // 애니메이션 커서(.ani)는 크기를 지정하면 읽지 못하는 경우가 있다.
                // 그럴 때는 원래 크기로라도 올린다. 아예 못 바꾸는 것보다는 낫다.
                h = Native.LoadImage(IntPtr.Zero, path, Native.IMAGE_CURSOR,
                                     0, 0, Native.LR_LOADFROMFILE);
            }
            if (h == IntPtr.Zero) { return false; }

            // SetSystemCursor 는 넘긴 핸들의 소유권을 가져간다. 직접 파괴하면 안 된다.
            return Native.SetSystemCursor(h, systemId);
        }

        /// <summary>
        /// 설정을 화면에 즉시 적용한다. 화살표를 바꾸지 못했을 때만 false 다.
        /// 나머지 커서는 최선을 다하되 실패해도 조용히 넘어간다 - 사용자가 할 수
        /// 있는 일이 없는데 경고창만 띄우면 방해가 되기 때문이다.
        /// </summary>
        internal static bool Apply(int size, bool useColor, Color color)
        {
            bool arrowOk;

            if (useColor)
            {
                string path = Path.Combine(DataDir, "arrow.cur");
                int hotspot = ArrowRenderer.HotspotFor(size);
                using (Bitmap bmp = ArrowRenderer.Render(size, color))
                {
                    File.WriteAllBytes(path, CursorFile.Build(bmp, hotspot, hotspot));
                }
                arrowOk = SetFromFile(path, size, CursorSlot.Arrow.SystemId);
            }
            else
            {
                arrowOk = SetFromFile(ReadCursorPath(CursorSlot.Arrow.RegistryName), size,
                                      CursorSlot.Arrow.SystemId);
            }

            // 나머지 커서는 색을 건드리지 않고 크기만 맞춘다. 화살표만 커지면
            // 글자 입력 커서 등이 그대로 작아서 보기에 어색하기 때문이다.
            // 레지스트리에 경로가 비어 있는 커서(윈도우 내장 기본값)는 건너뛴다.
            foreach (CursorSlot slot in CursorSlot.Others)
            {
                string p = ReadCursorPath(slot.RegistryName);
                if (p == null) { continue; }
                SetFromFile(p, size, slot.SystemId);
            }

            return arrowOk;
        }

        /// <summary>윈도우 기본 커서로 되돌린다.</summary>
        internal static void Restore()
        {
            Native.SystemParametersInfo(Native.SPI_SETCURSORS, 0, IntPtr.Zero,
                                        Native.SPIF_SENDCHANGE);
        }
    }

    // ------------------------------------------------------------ 설정 저장
    // exe 옆 텍스트 파일 한 장에 전부 담는다. 형식이 단순해서 손으로 고쳐도 된다.
    //   size=96
    //   color=#FF0000      (또는 system = 윈도우 기본 커서 색)
    //   autostart=1
    //   preset1=96,#FF0000
    //   preset2=160,system
    internal sealed class Preset
    {
        internal int Size;
        internal bool UseColor;
        internal Color Color;

        internal Preset(int size, bool useColor, Color color)
        {
            Size = size;
            UseColor = useColor;
            Color = color;
        }

        internal static Preset Default()
        {
            return new Preset(32, false, Color.White);
        }

        internal string Serialize()
        {
            return Size.ToString(CultureInfo.InvariantCulture) + "," + SerializeColor();
        }

        internal string SerializeColor()
        {
            if (!UseColor) { return "system"; }
            return "#" + Color.R.ToString("X2", CultureInfo.InvariantCulture)
                       + Color.G.ToString("X2", CultureInfo.InvariantCulture)
                       + Color.B.ToString("X2", CultureInfo.InvariantCulture);
        }

        internal static Preset Parse(string text)
        {
            if (string.IsNullOrEmpty(text)) { return null; }
            string[] parts = text.Split(',');
            if (parts.Length != 2) { return null; }
            int size;
            if (!int.TryParse(parts[0].Trim(), NumberStyles.Integer,
                              CultureInfo.InvariantCulture, out size)) { return null; }
            size = Settings.ClampSize(size);
            bool useColor;
            Color color;
            if (!ParseColor(parts[1].Trim(), out useColor, out color)) { return null; }
            return new Preset(size, useColor, color);
        }

        internal static bool ParseColor(string text, out bool useColor, out Color color)
        {
            useColor = false;
            color = Color.White;
            if (string.IsNullOrEmpty(text)) { return false; }
            if (string.Equals(text, "system", StringComparison.OrdinalIgnoreCase)) { return true; }
            string hex = text.TrimStart('#');
            if (hex.Length != 6) { return false; }
            int rgb;
            if (!int.TryParse(hex, NumberStyles.HexNumber,
                              CultureInfo.InvariantCulture, out rgb)) { return false; }
            useColor = true;
            color = Color.FromArgb((rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF);
            return true;
        }
    }

    internal static class Settings
    {
        internal const int MinSize = 32;
        internal const int MaxSize = 256;
        internal const int SizeStep = 16;

        internal static Preset Current = Preset.Default();
        internal static Preset Slot1 = null;
        internal static Preset Slot2 = null;
        internal static bool AutoStart = false;

        internal static int ClampSize(int size)
        {
            int snapped = (int)Math.Round((double)(size - MinSize) / SizeStep) * SizeStep + MinSize;
            if (snapped < MinSize) { return MinSize; }
            if (snapped > MaxSize) { return MaxSize; }
            return snapped;
        }

        private const string FileName = "cursor-settings.txt";

        // 기본은 exe 옆이다. 들고 다니는 프로그램이라 설정도 같이 따라가는 편이 낫다.
        // 다만 Program Files 처럼 쓸 수 없는 곳에 두면 저장이 실패하므로,
        // 그때는 %LOCALAPPDATA% 로 조용히 옮겨 간다. 적용할 때마다 경고창을
        // 띄우는 것보다 낫기 때문이다.
        private static string ExeSettingsPath
        {
            get
            {
                string dir = Path.GetDirectoryName(Application.ExecutablePath);
                if (string.IsNullOrEmpty(dir)) { return null; }
                return Path.Combine(dir, FileName);
            }
        }

        private static string LocalSettingsPath
        {
            get { return Path.Combine(CursorApplier.DataDirPath, FileName); }
        }

        private static bool CanWriteTo(string dir)
        {
            try
            {
                string probe = Path.Combine(dir, "." + Guid.NewGuid().ToString("N") + ".tmp");
                using (new FileStream(probe, FileMode.CreateNew, FileAccess.Write)) { }
                File.Delete(probe);
                return true;
            }
            catch (Exception)
            {
                return false;
            }
        }

        private static string _savePath;

        /// <summary>이번 실행에서 설정을 저장할 위치. 한 번 정하면 유지한다.</summary>
        private static string SavePath
        {
            get
            {
                if (_savePath != null) { return _savePath; }
                string exePath = ExeSettingsPath;
                if (exePath != null && CanWriteTo(Path.GetDirectoryName(exePath)))
                {
                    _savePath = exePath;
                }
                else
                {
                    _savePath = LocalSettingsPath;
                }
                return _savePath;
            }
        }

        /// <summary>
        /// 읽을 파일을 고른다. 저장 위치에 파일이 있으면 그게 최신이다.
        /// 없으면 exe 옆을 본다 - exe 와 함께 배포된 설정을 첫 실행에서 읽기 위해서다.
        /// </summary>
        private static string ResolveLoadPath()
        {
            string save = SavePath;
            if (File.Exists(save)) { return save; }

            string exePath = ExeSettingsPath;
            if (exePath != null && File.Exists(exePath)) { return exePath; }

            string local = LocalSettingsPath;
            if (File.Exists(local)) { return local; }

            return null;
        }

        internal static void Load()
        {
            try
            {
                string path = ResolveLoadPath();
                if (path == null) { return; }
                foreach (string raw in File.ReadAllLines(path, Encoding.UTF8))
                {
                    string line = raw.Trim();
                    if (line.Length == 0 || line.StartsWith("#")) { continue; }
                    int eq = line.IndexOf('=');
                    if (eq <= 0) { continue; }
                    string key = line.Substring(0, eq).Trim().ToLowerInvariant();
                    string val = line.Substring(eq + 1).Trim();

                    if (key == "size")
                    {
                        int n;
                        if (int.TryParse(val, NumberStyles.Integer,
                                         CultureInfo.InvariantCulture, out n))
                        {
                            Current.Size = ClampSize(n);
                        }
                    }
                    else if (key == "color")
                    {
                        bool use;
                        Color c;
                        if (Preset.ParseColor(val, out use, out c))
                        {
                            Current.UseColor = use;
                            Current.Color = c;
                        }
                    }
                    else if (key == "autostart") { AutoStart = (val == "1"); }
                    else if (key == "preset1") { Slot1 = Preset.Parse(val); }
                    else if (key == "preset2") { Slot2 = Preset.Parse(val); }
                }
            }
            catch (Exception)
            {
                // 설정 파일이 깨졌으면 기본값으로 계속 진행한다. 여기서 멈출 이유가 없다.
            }
        }

        private static string BuildText()
        {
            StringBuilder sb = new StringBuilder();
            sb.AppendLine("# CustomizeCursor 설정 파일");
            sb.AppendLine("size=" + Current.Size.ToString(CultureInfo.InvariantCulture));
            sb.AppendLine("color=" + Current.SerializeColor());
            sb.AppendLine("autostart=" + (AutoStart ? "1" : "0"));
            if (Slot1 != null) { sb.AppendLine("preset1=" + Slot1.Serialize()); }
            if (Slot2 != null) { sb.AppendLine("preset2=" + Slot2.Serialize()); }
            return sb.ToString();
        }

        private static string TryWrite(string path, string text)
        {
            try
            {
                string dir = Path.GetDirectoryName(path);
                if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir))
                {
                    Directory.CreateDirectory(dir);
                }
                File.WriteAllText(path, text, Encoding.UTF8);
                return null;
            }
            catch (Exception ex)
            {
                return ex.Message;
            }
        }

        /// <summary>저장한다. 성공하면 null, 실패하면 오류 메시지를 돌려준다.</summary>
        internal static string Save()
        {
            string text = BuildText();

            string primary = SavePath;
            string error = TryWrite(primary, text);
            if (error == null) { return null; }

            // 폴더는 쓸 수 있는데 파일만 읽기 전용인 경우가 있다.
            // 그럴 때도 %LOCALAPPDATA% 로 넘어가고, 이후 저장은 계속 그쪽으로 한다.
            string fallback = LocalSettingsPath;
            if (!string.Equals(primary, fallback, StringComparison.OrdinalIgnoreCase))
            {
                if (TryWrite(fallback, text) == null)
                {
                    _savePath = fallback;
                    return null;
                }
            }

            return error;
        }

        private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
        private const string RunName = "CustomizeCursor";

        // SetSystemCursor 로 바꾼 커서는 로그오프하면 사라진다. 그래서 로그온할 때
        // 창 없이 한 번 적용하고 끝나는 /apply 를 시작 프로그램에 등록한다.
        internal static void ApplyAutoStart()
        {
            try
            {
                using (RegistryKey key = Registry.CurrentUser.OpenSubKey(RunKey, true))
                {
                    if (key == null) { return; }
                    if (AutoStart)
                    {
                        key.SetValue(RunName, "\"" + Application.ExecutablePath + "\" /apply");
                    }
                    else if (key.GetValue(RunName) != null)
                    {
                        key.DeleteValue(RunName, false);
                    }
                }
            }
            catch (Exception)
            {
                // 등록에 실패해도 이번 세션의 커서 적용에는 영향이 없다.
            }
        }
    }

    // ------------------------------------------------------------ 창
    internal sealed class MainForm : Form
    {
        private readonly TrackBar _size = new TrackBar();
        private readonly Label _sizeText = new Label();
        private readonly Panel _preview = new Panel();
        private readonly Label _colorText = new Label();
        private readonly CheckBox _autoStart = new CheckBox();
        private readonly List<Button> _swatches = new List<Button>();

        // 트랙바는 16픽셀 단위로만 움직이게 눈금 값을 그대로 배수로 쓴다.
        private const int Step = Settings.SizeStep;

        internal MainForm()
        {
            Text = "커서 크기/색상";
            FormBorderStyle = FormBorderStyle.FixedSingle;
            MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            ClientSize = new Size(384, 452);
            Font = new Font("맑은 고딕", 9f);

            BuildPreview();
            BuildSizeSection();
            BuildColorSection();
            BuildPresetSection();
            BuildActionSection();

            SyncFromSettings();
        }

        private void BuildPreview()
        {
            Label title = new Label();
            title.Text = "미리보기";
            title.SetBounds(12, 12, 100, 18);
            Controls.Add(title);

            _preview.SetBounds(12, 32, 124, 124);
            _preview.BackColor = Color.FromArgb(226, 226, 226);
            _preview.BorderStyle = BorderStyle.FixedSingle;
            _preview.Paint += PreviewPaint;
            Controls.Add(_preview);

            _sizeText.SetBounds(148, 60, 224, 60);
            Controls.Add(_sizeText);
        }

        private void BuildSizeSection()
        {
            Label label = new Label();
            label.Text = "크기";
            label.SetBounds(12, 166, 100, 18);
            Controls.Add(label);

            _size.SetBounds(8, 186, 368, 45);
            _size.Minimum = Settings.MinSize / Step;   // 2  -> 32px
            _size.Maximum = Settings.MaxSize / Step;   // 16 -> 256px
            _size.TickFrequency = 1;
            _size.ValueChanged += delegate
            {
                Settings.Current.Size = _size.Value * Step;
                SyncPreview();
            };
            Controls.Add(_size);
        }

        private void BuildColorSection()
        {
            Label label = new Label();
            label.Text = "색상";
            label.SetBounds(12, 236, 100, 18);
            Controls.Add(label);

            FlowLayoutPanel flow = new FlowLayoutPanel();
            flow.SetBounds(12, 256, 364, 40);
            flow.FlowDirection = FlowDirection.LeftToRight;
            flow.WrapContents = false;
            Controls.Add(flow);

            AddSwatch(flow, "기본", Color.Empty, 48);
            AddSwatch(flow, null, Color.White, 32);
            AddSwatch(flow, null, Color.Black, 32);
            AddSwatch(flow, null, Color.FromArgb(230, 0, 0), 32);
            AddSwatch(flow, null, Color.FromArgb(255, 140, 0), 32);
            AddSwatch(flow, null, Color.FromArgb(255, 214, 0), 32);
            AddSwatch(flow, null, Color.FromArgb(0, 180, 60), 32);
            AddSwatch(flow, null, Color.FromArgb(0, 120, 240), 32);
            AddSwatch(flow, null, Color.FromArgb(230, 0, 160), 32);

            Button pick = new Button();
            pick.Text = "직접 선택…";
            pick.SetBounds(12, 302, 100, 26);
            pick.Click += PickColor;
            Controls.Add(pick);

            _colorText.SetBounds(120, 306, 256, 20);
            Controls.Add(_colorText);
        }

        private void AddSwatch(FlowLayoutPanel parent, string text, Color color, int width)
        {
            Button b = new Button();
            b.Width = width;
            b.Height = 32;
            b.Margin = new Padding(0, 0, 4, 0);
            b.FlatStyle = FlatStyle.Flat;
            b.Tag = color;
            if (text != null)
            {
                b.Text = text;
                b.UseVisualStyleBackColor = true;
            }
            else
            {
                b.BackColor = color;
            }
            b.Click += delegate
            {
                Color picked = (Color)b.Tag;
                Settings.Current.UseColor = !picked.IsEmpty;
                if (!picked.IsEmpty) { Settings.Current.Color = picked; }
                SyncPreview();
            };
            parent.Controls.Add(b);
            _swatches.Add(b);
        }

        private void PickColor(object sender, EventArgs e)
        {
            using (ColorDialog dialog = new ColorDialog())
            {
                dialog.FullOpen = true;
                dialog.Color = Settings.Current.UseColor ? Settings.Current.Color : Color.Red;
                if (dialog.ShowDialog(this) != DialogResult.OK) { return; }
                Settings.Current.UseColor = true;
                Settings.Current.Color = dialog.Color;
                SyncPreview();
            }
        }

        private void BuildPresetSection()
        {
            Label label = new Label();
            label.Text = "프리셋";
            label.SetBounds(12, 336, 100, 18);
            Controls.Add(label);

            AddPreset(12, 1);
            AddPreset(196, 2);

            _autoStart.Text = "윈도우 시작 시 자동 적용";
            _autoStart.SetBounds(12, 392, 250, 22);
            _autoStart.CheckedChanged += delegate { Settings.AutoStart = _autoStart.Checked; };
            Controls.Add(_autoStart);
        }

        private void AddPreset(int x, int slot)
        {
            Button load = new Button();
            load.Text = "프리셋 " + slot.ToString(CultureInfo.InvariantCulture);
            load.SetBounds(x, 356, 106, 28);
            load.Click += delegate
            {
                Preset p = (slot == 1) ? Settings.Slot1 : Settings.Slot2;
                if (p == null)
                {
                    MessageBox.Show(this, "저장된 프리셋이 없습니다.\r\n원하는 설정을 고른 뒤 [저장]을 누르세요.",
                                    "프리셋", MessageBoxButtons.OK, MessageBoxIcon.Information);
                    return;
                }
                Settings.Current = new Preset(p.Size, p.UseColor, p.Color);
                SyncFromSettings();
                DoApply();
            };
            Controls.Add(load);

            Button save = new Button();
            save.Text = "저장";
            save.SetBounds(x + 110, 356, 62, 28);
            save.Click += delegate
            {
                Preset p = new Preset(Settings.Current.Size, Settings.Current.UseColor,
                                      Settings.Current.Color);
                if (slot == 1) { Settings.Slot1 = p; } else { Settings.Slot2 = p; }
                SaveSettings();
            };
            Controls.Add(save);
        }

        private void BuildActionSection()
        {
            Button apply = new Button();
            apply.Text = "적용";
            apply.SetBounds(12, 418, 176, 30);
            apply.Click += delegate { DoApply(); };
            Controls.Add(apply);
            AcceptButton = apply;

            Button restore = new Button();
            restore.Text = "윈도우 기본으로";
            restore.SetBounds(200, 418, 176, 30);
            restore.Click += delegate { CursorApplier.Restore(); };
            Controls.Add(restore);
        }

        private void DoApply()
        {
            bool arrowOk;
            try
            {
                arrowOk = CursorApplier.Apply(Settings.Current.Size,
                                              Settings.Current.UseColor,
                                              Settings.Current.Color);
            }
            catch (Exception ex)
            {
                MessageBox.Show(this, "커서를 적용하지 못했습니다.\r\n\r\n" + ex.Message,
                                "오류", MessageBoxButtons.OK, MessageBoxIcon.Error);
                return;
            }
            SaveSettings();
            if (!arrowOk)
            {
                MessageBox.Show(this, "화살표 커서를 바꾸지 못했습니다.",
                                "적용 실패", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
        }

        private void SaveSettings()
        {
            Settings.ApplyAutoStart();
            string error = Settings.Save();
            if (error != null)
            {
                MessageBox.Show(this, "설정을 저장하지 못했습니다.\r\n\r\n" + error,
                                "저장 실패", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
        }

        private void SyncFromSettings()
        {
            _size.Value = Settings.ClampSize(Settings.Current.Size) / Step;
            _autoStart.Checked = Settings.AutoStart;
            SyncPreview();
        }

        private void SyncPreview()
        {
            int size = Settings.Current.Size;
            double ratio = (double)size / Settings.MinSize;
            _sizeText.Text = size.ToString(CultureInfo.InvariantCulture) + " px"
                + "\r\n윈도우 기본(32px)의 "
                + ratio.ToString("0.#", CultureInfo.InvariantCulture) + "배";

            _colorText.Text = Settings.Current.UseColor
                ? Settings.Current.SerializeColor()
                : "윈도우 기본 커서 색";

            foreach (Button b in _swatches)
            {
                Color tag = (Color)b.Tag;
                bool selected = Settings.Current.UseColor
                    ? (!tag.IsEmpty && tag.ToArgb() == Settings.Current.Color.ToArgb())
                    : tag.IsEmpty;
                b.FlatAppearance.BorderSize = selected ? 3 : 1;
                b.FlatAppearance.BorderColor = selected ? Color.FromArgb(0, 90, 200)
                                                        : Color.FromArgb(160, 160, 160);
            }

            _preview.Invalidate();
        }

        private void PreviewPaint(object sender, PaintEventArgs e)
        {
            // 미리보기는 항상 우리가 그리는 화살표를 쓴다. '기본'을 골랐을 때는
            // 실제로 적용되는 윈도우 화살표와 모양이 조금 다를 수 있다.
            Color fill = Settings.Current.UseColor ? Settings.Current.Color : Color.White;
            int size = Settings.Current.Size;
            int box = Math.Min(_preview.ClientSize.Width, _preview.ClientSize.Height) - 8;
            int drawn = Math.Min(size, box);

            using (Bitmap bmp = ArrowRenderer.Render(Math.Max(drawn, 16), fill))
            {
                e.Graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
                e.Graphics.DrawImage(bmp, 4, 4, drawn, drawn);
            }

            if (size > box)
            {
                using (SolidBrush b = new SolidBrush(Color.FromArgb(110, 110, 110)))
                {
                    e.Graphics.DrawString("실제로는 더 큽니다", Font, b, 6,
                                          _preview.ClientSize.Height - 18);
                }
            }
        }
    }

    // ------------------------------------------------------------ 진입점
    internal static class Program
    {
        [STAThread]
        internal static void Main(string[] args)
        {
            Settings.Load();

            // 로그온 시 시작 프로그램으로 실행될 때는 창 없이 적용만 하고 끝난다.
            for (int i = 0; i < args.Length; i++)
            {
                if (string.Equals(args[i], "/apply", StringComparison.OrdinalIgnoreCase))
                {
                    try
                    {
                        CursorApplier.Apply(Settings.Current.Size,
                                            Settings.Current.UseColor,
                                            Settings.Current.Color);
                    }
                    catch (Exception)
                    {
                        // 로그온 중이라 보여줄 창이 없다. 조용히 끝낸다.
                    }
                    return;
                }
            }

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new MainForm());
        }
    }
}
