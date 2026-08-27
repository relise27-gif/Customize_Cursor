<#
================================================================================
 cursor-probe.ps1  —  마우스 커서 레지스트리 검증 스크립트
================================================================================
 목적
   1) 윈도우 설정에서 커서를 바꿀 때 실제로 어떤 레지스트리 값이 변하는지 관찰
   2) 그 값을 코드로 직접 써넣었을 때 재로그인 없이 즉시 반영되는지 확인

 실행 방법 (PowerShell 창에서)
   powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Show
   powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Watch
   powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Apply -Size 96 -Color "#FF0000" -Type 6
   powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Files
   powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode ApplyScheme -Style Black -Size 64
   powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode RefreshMatrix
   powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode SetCursor -Size 192
   powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Restore

 관리자 권한 불필요 (HKCU만 건드림)
 실행 기록은 cursor-probe-log.txt 에 누적됩니다. 그 파일을 그대로 붙여넣으면 됩니다.
================================================================================
#>

param(
    [ValidateSet('Show', 'Watch', 'Apply', 'ApplyScheme', 'Files', 'Refresh', 'RefreshMatrix', 'SetCursor', 'Backup', 'Restore')]
    [string]$Mode = 'Show',

    [ValidateSet('White', 'Black', 'Inverted', 'Custom')]
    [string]$Style = 'White',   # ApplyScheme 전용. 커서 스킴 경로를 직접 써넣을 때의 스타일

    [int]$Size = 0,          # CursorBaseSize. 32 = 기본. 설정 슬라이더 1~15 => 32~256
    [string]$Color = '',     # "#RRGGBB"
    [int]$Type = -1,         # CursorType. 값 의미는 Watch 모드로 직접 알아낼 것
    [switch]$RgbOrder,       # 색상을 COLORREF(BGR) 대신 0x00RRGGBB 순서로 기록
    [string]$CurFile = '',   # SetCursor 전용. 비우면 %SystemRoot%\cursors\aero_arrow.cur

    [switch]$NoLog           # 로그 파일 기록 끄기
)

$ErrorActionPreference = 'Stop'

$CursorsKey = 'HKCU:\Control Panel\Cursors'
$AccessKey  = 'HKCU:\Software\Microsoft\Accessibility'
$BackupFile = Join-Path $PSScriptRoot 'cursor-backup.json'
$LogFile    = Join-Path $PSScriptRoot 'cursor-probe-log.txt'

# --- 로그 기록 ----------------------------------------------------------------
$script:Transcribing = $false
if (-not $NoLog) {
    try {
        Start-Transcript -Path $LogFile -Append -ErrorAction Stop | Out-Null
        $script:Transcribing = $true
    } catch {
        Write-Host "  (로그 기록 실패 - 계속 진행합니다: $($_.Exception.Message))" -ForegroundColor DarkGray
    }
}

# --- SystemParametersInfo P/Invoke -------------------------------------------
if (-not ('Win32.Spi' -as [type])) {
    Add-Type -Namespace Win32 -Name Spi -MemberDefinition @'
[DllImport("user32.dll", SetLastError = true)]
public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, IntPtr pvParam, uint fWinIni);

[DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
public static extern IntPtr LoadImage(IntPtr hinst, string lpszName, uint uType,
                                      int cxDesired, int cyDesired, uint fuLoad);

[DllImport("user32.dll", SetLastError = true)]
public static extern bool SetSystemCursor(IntPtr hcur, uint id);
'@
}

$IMAGE_CURSOR    = 2
$LR_LOADFROMFILE = 0x0010
$OCR_NORMAL      = 32512

$SPI_SETCURSORS      = 0x0057
$SPIF_UPDATEINIFILE  = 0x01
$SPIF_SENDCHANGE     = 0x02

# SPIF_UPDATEINIFILE 을 함께 넘기면 반환값이 False 로 오면서도 커서 갱신은
# 실제로 수행되는 것으로 관찰됐다(2026-08-27, build 26200). 반환값만 보고
# 실패로 단정하면 안 된다. 기본값은 SPIF_SENDCHANGE 단독.
function Invoke-CursorRefresh {
    param([uint32]$Flags = 0x02)
    $ok = [Win32.Spi]::SystemParametersInfo($SPI_SETCURSORS, 0, [IntPtr]::Zero, $Flags)
    $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    $color = if ($ok) { 'Green' } else { 'Yellow' }
    Write-Host ("  SPI_SETCURSORS(flags=0x{0:X2}) 반환={1}  LastError={2}" -f $Flags, $ok, $err) -ForegroundColor $color
    Write-Host "  (반환값이 무엇이든 화면 반영 여부는 눈으로 확인해야 합니다)" -ForegroundColor DarkGray
    return $ok
}

# 어떤 플래그 조합이 통하는지 한 번에 확인
function Invoke-RefreshMatrix {
    Write-Host ""
    Write-Host "=== SPI_SETCURSORS 플래그 조합 ===" -ForegroundColor Cyan
    foreach ($f in @(0x00, 0x01, 0x02, 0x03)) {
        $name = switch ($f) {
            0 { '없음' }
            1 { 'UPDATEINIFILE' }
            2 { 'SENDCHANGE' }
            3 { 'UPDATEINIFILE|SENDCHANGE' }
        }
        $ok  = [Win32.Spi]::SystemParametersInfo($SPI_SETCURSORS, 0, [IntPtr]::Zero, $f)
        $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        Write-Host ("  flags=0x{0:X2}  {1,-26} 반환={2,-5} LastError={3}" -f $f, $name, $ok, $err)
    }
    Write-Host ""
}

# --- SetSystemCursor: .cur 파일을 원하는 픽셀 크기로 직접 올려본다 ------------
# 레지스트리의 CursorBaseSize 가 SPI_SETCURSORS 로 재적용되지 않는 것으로
# 보이므로, 크기를 우리가 직접 지정할 수 있는지 확인한다. 이게 되면 크기
# 조절은 이 경로로 구현할 수 있다.
function Invoke-SetSystemCursor {
    Write-Host ""
    Write-Host "=== SetSystemCursor 테스트 ===" -ForegroundColor Cyan
    Show-OsInfo
    Write-Host ""

    $path = if ($CurFile -ne '') { $CurFile } else { Join-Path $env:SystemRoot 'cursors\aero_arrow.cur' }
    if (-not (Test-Path $path)) { throw "커서 파일이 없습니다: $path" }
    $px = if ($Size -gt 0) { $Size } else { 0 }

    Write-Host "  파일 : $path"
    Write-Host "  요청 크기 : $(if ($px -gt 0) { "$px x $px" } else { '원본 크기' })"

    $h = [Win32.Spi]::LoadImage([IntPtr]::Zero, $path, $IMAGE_CURSOR, $px, $px, $LR_LOADFROMFILE)
    $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    if ($h -eq [IntPtr]::Zero) {
        Write-Host "  LoadImage 실패 (Win32 error $err)" -ForegroundColor Red
        return
    }
    Write-Host ("  LoadImage 성공 : handle 0x{0:X}" -f [int64]$h) -ForegroundColor Green

    # SetSystemCursor 는 핸들 소유권을 가져가므로 우리가 파괴하면 안 된다
    $ok = [Win32.Spi]::SetSystemCursor($h, $OCR_NORMAL)
    $err2 = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    $color = if ($ok) { 'Green' } else { 'Red' }
    Write-Host ("  SetSystemCursor(OCR_NORMAL) 반환={0}  LastError={1}" -f $ok, $err2) -ForegroundColor $color

    Write-Host ""
    Write-Host "  >>> 지금 마우스를 움직여보세요. 화살표 커서 크기가 바뀌었습니까?" -ForegroundColor White
    Write-Host "  되돌리기: -Mode Refresh  (시스템 커서를 레지스트리 기준으로 다시 읽어옴)" -ForegroundColor DarkGray
    Write-Host ""
}

# --- 레지스트리 읽기 (값 + 타입까지 보존) --------------------------------------
function Get-KeyValues([string]$path) {
    $out = [ordered]@{}
    if (-not (Test-Path $path)) { return $out }
    $key = Get-Item -Path $path
    foreach ($n in $key.GetValueNames()) {
        $display = if ($n -eq '') { '(default)' } else { $n }
        $out[$display] = [pscustomobject]@{
            Value = $key.GetValue($n, $null, 'DoNotExpandEnvironmentNames')
            Kind  = $key.GetValueKind($n).ToString()
        }
    }
    return $out
}

function Get-Snapshot {
    return @{
        Cursors       = Get-KeyValues $CursorsKey
        Accessibility = Get-KeyValues $AccessKey
    }
}

function Format-Color($dword) {
    if ($null -eq $dword) { return '(없음)' }
    $v = [int]$dword
    $b0 = $v -band 0xFF
    $b1 = ($v -shr 8) -band 0xFF
    $b2 = ($v -shr 16) -band 0xFF
    # COLORREF 는 0x00BBGGRR 로 저장되므로, 첫 바이트가 R 이다.
    $asColorRef = '#{0:X2}{1:X2}{2:X2}' -f $b0, $b1, $b2
    $asDirect   = '#{0:X2}{1:X2}{2:X2}' -f $b2, $b1, $b0
    return ('0x{0:X8}   COLORREF(BGR저장)로 해석 -> {1} / 0x00RRGGBB 직접저장으로 해석 -> {2}' -f $v, $asColorRef, $asDirect)
}

function Show-Value($name, $entry) {
    if ($null -eq $entry) { Write-Host "    $name = (없음)"; return }
    if ($name -eq 'CursorColor') {
        Write-Host "    $name = $(Format-Color $entry.Value)   [$($entry.Kind)]"
    } else {
        $v = $entry.Value
        if ($v -is [byte[]]) { $v = ($v | ForEach-Object { '{0:X2}' -f $_ }) -join ' ' }
        Write-Host "    $name = $v   [$($entry.Kind)]"
    }
}

function Show-OsInfo {
    try {
        $cv = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
        $ubr = if ($null -ne $cv.UBR) { ".$($cv.UBR)" } else { '' }
        Write-Host "  OS : $($cv.ProductName) / $($cv.DisplayVersion) / build $($cv.CurrentBuild)$ubr"
    } catch {
        Write-Host "  OS : (확인 실패)"
    }
    Write-Host "  PS : $($PSVersionTable.PSVersion)"
}

function Show-Current {
    Write-Host ""
    Write-Host "=== 현재 상태 ===" -ForegroundColor Cyan
    Show-OsInfo
    Write-Host ""

    $snap = Get-Snapshot

    Write-Host "  [Control Panel\Cursors]"
    if ($snap.Cursors.Count -eq 0) { Write-Host "    (값 없음)" }
    foreach ($k in ($snap.Cursors.Keys | Sort-Object)) { Show-Value $k $snap.Cursors[$k] }

    Write-Host ""
    Write-Host "  [Software\Microsoft\Accessibility]"
    if ($snap.Accessibility.Count -eq 0) {
        Write-Host "    (값 없음 - 접근성 커서 설정을 한 번도 안 건드린 상태)"
    }
    foreach ($k in ($snap.Accessibility.Keys | Sort-Object)) { Show-Value $k $snap.Accessibility[$k] }
    Write-Host ""
}

# --- Watch: 설정 앱을 만지는 동안 어떤 값이 변하는지 실시간 관찰 --------------
function Open-CursorSettings {
    # Windows 10 / 11 에서 URI 가 다를 수 있어 순서대로 시도
    foreach ($uri in @('ms-settings:easeofaccess-cursorandpointersize', 'ms-settings:easeofaccess-MousePointer')) {
        try { Start-Process $uri -ErrorAction Stop; return } catch { }
    }
    Write-Host "  설정 앱 자동 실행 실패 - 직접 열어주세요: 설정 > 접근성 > 마우스 포인터 및 터치" -ForegroundColor Yellow
}

function Start-Watch {
    Write-Host ""
    Write-Host "=== 관찰 모드 ===" -ForegroundColor Cyan
    Show-OsInfo
    Write-Host ""
    Write-Host "  설정 > 접근성 > 마우스 포인터 및 터치 를 열고"
    Write-Host "  크기 슬라이더와 색상을 이것저것 바꿔보세요."
    Write-Host "  변경되는 레지스트리 값이 아래에 실시간으로 찍힙니다."
    Write-Host "  종료: Ctrl+C"
    Write-Host ""
    Write-Host "  확인할 것"
    Write-Host "    1. 크기 슬라이더 1 -> 15 : CursorBaseSize 가 어떤 숫자로 변하는지"
    Write-Host "    2. 색상 흰색/검정/반전/사용자지정 : CursorType 이 각각 몇인지"
    Write-Host "    3. 사용자지정에서 순수 빨강(#FF0000) : CursorColor 가 0x000000FF 면"
    Write-Host "       COLORREF(BGR) 저장, 0x00FF0000 이면 RGB 직접 저장"
    Write-Host ""

    Open-CursorSettings

    $prev = Get-Snapshot
    while ($true) {
        Start-Sleep -Milliseconds 700
        $curr = Get-Snapshot

        foreach ($keyName in @('Cursors', 'Accessibility')) {
            $a = $prev[$keyName]
            $b = $curr[$keyName]
            $names = @($a.Keys) + @($b.Keys) | Sort-Object -Unique
            foreach ($n in $names) {
                $old = $a[$n]
                $new = $b[$n]
                $oldStr = if ($null -eq $old) { '(없음)' } else { "$($old.Value)" }
                $newStr = if ($null -eq $new) { '(없음)' } else { "$($new.Value)" }
                if ($oldStr -ne $newStr) {
                    $stamp = (Get-Date).ToString('HH:mm:ss')
                    if ($n -eq 'CursorColor' -and $null -ne $new) {
                        $newStr = Format-Color $new.Value
                    }
                    Write-Host "[$stamp] $keyName\$n : '$oldStr' -> '$newStr'" -ForegroundColor Yellow
                }
            }
        }
        $prev = $curr
    }
}

# --- 색상 값 기록 -------------------------------------------------------------
function Set-CursorColorValue {
    $hex = $Color.TrimStart('#')
    if ($hex.Length -ne 6) { throw "Color는 #RRGGBB 형식이어야 합니다." }
    $r = [Convert]::ToInt32($hex.Substring(0, 2), 16)
    $g = [Convert]::ToInt32($hex.Substring(2, 2), 16)
    $b = [Convert]::ToInt32($hex.Substring(4, 2), 16)

    if ($RgbOrder) {
        $dword = ($r -shl 16) -bor ($g -shl 8) -bor $b        # 0x00RRGGBB
        $order = '0x00RRGGBB'
    } else {
        $dword = ($b -shl 16) -bor ($g -shl 8) -bor $r        # COLORREF = 0x00BBGGRR (Watch 로 확인 완료)
        $order = 'COLORREF (0x00BBGGRR)'
    }

    if (-not (Test-Path $AccessKey)) { New-Item -Path $AccessKey -Force | Out-Null }
    Set-ItemProperty -Path $AccessKey -Name 'CursorColor' -Value $dword -Type DWord
    Write-Host ("  CursorColor <- 0x{0:X8}  [$order 순서로 기록]" -f $dword)
}

# --- Apply: 값을 직접 써넣고 즉시 반영되는지 확인 -----------------------------
function Set-CursorValues {
    Write-Host ""
    Write-Host "=== 적용 테스트 ===" -ForegroundColor Cyan
    Show-OsInfo
    Write-Host ""

    if (-not (Test-Path $AccessKey)) { New-Item -Path $AccessKey -Force | Out-Null }

    if ($Size -gt 0) {
        Set-ItemProperty -Path $CursorsKey -Name 'CursorBaseSize' -Value $Size -Type DWord
        Write-Host "  CursorBaseSize <- $Size"
    }

    if ($Type -ge 0) {
        Set-ItemProperty -Path $AccessKey -Name 'CursorType' -Value $Type -Type DWord
        Write-Host "  CursorType <- $Type"
    } elseif ($Color -ne '') {
        Write-Host "  경고: -Type 을 주지 않았습니다. CursorType이 '사용자 지정'이 아니면" -ForegroundColor Yellow
        Write-Host "        색상 값을 써도 화면에 반영되지 않습니다. Watch 모드로 값을 먼저 확인하세요." -ForegroundColor Yellow
    }

    if ($Color -ne '') { Set-CursorColorValue }

    Show-ArrowStamp '적용 전'
    Write-Host ""
    Invoke-CursorRefresh | Out-Null
    Start-Sleep -Milliseconds 500
    Show-ArrowStamp '적용 후'

    # 설정 앱이 열려 있으면 값을 되돌려 쓸 수 있으므로, 실제로 남았는지 다시 읽어본다
    Write-Host ""
    Write-Host "  [기록 후 재확인]"
    $after = Get-Snapshot
    Show-Value 'CursorBaseSize' $after.Cursors['CursorBaseSize']
    Show-Value 'CursorType'     $after.Accessibility['CursorType']
    Show-Value 'CursorColor'    $after.Accessibility['CursorColor']

    Write-Host ""
    Write-Host "  >>> 지금 마우스를 움직여보세요." -ForegroundColor White
    Write-Host "  >>> 즉시 바뀌었다면 이 프로젝트는 레지스트리 방식으로 진행 가능합니다."
    Write-Host "  >>> 안 바뀌었다면 로그오프 후 다시 확인해보세요."
    Write-Host "      (로그오프해야만 바뀐다면 커스텀 .cur 생성 방식으로 전환 필요)"
    Write-Host ""
    Write-Host "  원래대로: -Mode Restore" -ForegroundColor DarkGray
    Write-Host ""
}


# --- 윈도우가 생성한 커서 파일 관찰 -------------------------------------------
# 색상을 바꾸면 윈도우는 %LOCALAPPDATA%\Microsoft\Windows\Cursors\*_eoa.cur 를
# 새로 만들어서 커서 경로를 거기로 돌린다. 즉 색칠은 레지스트리 값이 아니라
# 이 파일이 담당한다. 이 파일이 언제 다시 만들어지는지가 이 프로젝트의 핵심이다.
$EoaDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Cursors'

function Show-EoaFiles {
    Write-Host ""
    Write-Host "=== 윈도우 생성 커서 파일 ($EoaDir) ===" -ForegroundColor Cyan
    if (-not (Test-Path $EoaDir)) {
        Write-Host "  (폴더 없음 - 사용자 지정 색을 한 번도 적용하지 않은 상태)"
        Write-Host ""
        return
    }
    $files = Get-ChildItem -Path $EoaDir -File -ErrorAction SilentlyContinue | Sort-Object Name
    if (-not $files) { Write-Host "  (파일 없음)"; Write-Host ""; return }
    Write-Host ("  {0,-22} {1,8}  {2}" -f '파일', '크기', '마지막 수정 시각')
    foreach ($f in $files) {
        Write-Host ("  {0,-22} {1,8}  {2}" -f $f.Name, $f.Length, $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))
    }
    Write-Host ""
}

function Show-ArrowStamp([string]$label) {
    $arrow = Join-Path $EoaDir 'arrow_eoa.cur'
    if (Test-Path $arrow) {
        $f = Get-Item $arrow
        Write-Host "  [$label] arrow_eoa.cur  크기 $($f.Length)  수정 $($f.LastWriteTime.ToString('HH:mm:ss'))" -ForegroundColor DarkCyan
    } else {
        Write-Host "  [$label] arrow_eoa.cur 없음" -ForegroundColor DarkCyan
    }
}

# --- 커서 스킴 경로를 직접 써넣기 ---------------------------------------------
# CursorType 만 바꿔도 Cursors\Arrow 등의 경로는 그대로 남는다. 실제로 화면에
# 그려지는 것은 그 경로가 가리키는 파일이므로, 경로까지 직접 써야 바뀔 수 있다.
$SchemeMap = @{
    'White' = @{
        Name = 'Windows Aero'; Root = '%SystemRoot%\cursors\'
        Files = [ordered]@{
            AppStarting='aero_working.ani'; Arrow='aero_arrow.cur'; Crosshair=''; Hand='aero_link.cur'
            Help='aero_helpsel.cur'; IBeam=''; No='aero_unavail.cur'; NWPen='aero_pen.cur'
            Person='aero_person.cur'; Pin='aero_pin.cur'; SizeAll='aero_move.cur'; SizeNESW='aero_nesw.cur'
            SizeNS='aero_ns.cur'; SizeNWSE='aero_nwse.cur'; SizeWE='aero_ew.cur'; UpArrow='aero_up.cur'
            Wait='aero_busy.ani'
        }
    }
    'Black' = @{
        Name = 'Windows Black'; Root = '%SystemRoot%\cursors\'
        Files = [ordered]@{
            AppStarting='wait_r.cur'; Arrow='arrow_r.cur'; Crosshair='cross_r.cur'; Hand=''
            Help='help_r.cur'; IBeam='beam_r.cur'; No='no_r.cur'; NWPen='pen_r.cur'
            Person='person_r.cur'; Pin='pin_r.cur'; SizeAll='move_r.cur'; SizeNESW='size1_r.cur'
            SizeNS='size4_r.cur'; SizeNWSE='size2_r.cur'; SizeWE='size3_r.cur'; UpArrow='up_r.cur'
            Wait='busy_r.cur'
        }
    }
    'Inverted' = @{
        Name = 'Windows Inverted'; Root = '%SystemRoot%\cursors\'
        Files = [ordered]@{
            AppStarting='wait_i.cur'; Arrow='arrow_i.cur'; Crosshair='cross_i.cur'; Hand='aero_link_i.cur'
            Help='help_i.cur'; IBeam='beam_i.cur'; No='no_i.cur'; NWPen='pen_i.cur'
            Person='person_i.cur'; Pin='pin_i.cur'; SizeAll='move_i.cur'; SizeNESW='size1_i.cur'
            SizeNS='size4_i.cur'; SizeNWSE='size2_i.cur'; SizeWE='size3_i.cur'; UpArrow='up_i.cur'
            Wait='busy_i.cur'
        }
    }
    'Custom' = @{
        Name = 'Windows Aero'; Root = '$EOA$'
        Files = [ordered]@{
            AppStarting='busy_eoa.cur'; Arrow='arrow_eoa.cur'; Crosshair='cross_eoa.cur'; Hand='link_eoa.cur'
            Help='helpsel_eoa.cur'; IBeam='ibeam_eoa.cur'; No='unavail_eoa.cur'; NWPen='pen_eoa.cur'
            Person='person_eoa.cur'; Pin='pin_eoa.cur'; SizeAll='move_eoa.cur'; SizeNESW='nesw_eoa.cur'
            SizeNS='ns_eoa.cur'; SizeNWSE='nwse_eoa.cur'; SizeWE='ew_eoa.cur'; UpArrow='up_eoa.cur'
            Wait='wait_eoa.cur'
        }
    }
}

$StyleToCursorType = @{ 'White' = 0; 'Black' = 1; 'Inverted' = 2; 'Custom' = 6 }

function Set-CursorScheme {
    Write-Host ""
    Write-Host "=== 스킴 경로 직접 적용 테스트 (Style = $Style) ===" -ForegroundColor Cyan
    Show-OsInfo
    Write-Host ""

    $scheme  = $SchemeMap[$Style]
    $isCustom = ($scheme.Root -eq '$EOA$')
    $kind    = if ($isCustom) { 'String' } else { 'ExpandString' }
    $root    = if ($isCustom) { $EoaDir.TrimEnd('\') + '\' } else { $scheme.Root }

    if ($isCustom) {
        $missing = @()
        foreach ($fn in $scheme.Files.Values) {
            if ($fn -ne '' -and -not (Test-Path (Join-Path $EoaDir $fn))) { $missing += $fn }
        }
        if ($missing.Count -gt 0) {
            Write-Host "  경고: 아래 파일이 아직 없습니다. 설정 앱에서 사용자 지정 색을 한 번 적용해야 생깁니다." -ForegroundColor Yellow
            Write-Host "        $($missing -join ', ')" -ForegroundColor Yellow
        }
    }

    Show-ArrowStamp '적용 전'

    Set-ItemProperty -Path $CursorsKey -Name '(default)' -Value $scheme.Name -Type String
    Write-Host "  구성표 <- $($scheme.Name)"
    foreach ($n in $scheme.Files.Keys) {
        $fn = $scheme.Files[$n]
        $val = if ($fn -eq '') { '' } else { "$root$fn" }
        Set-ItemProperty -Path $CursorsKey -Name $n -Value $val -Type $kind
    }
    Write-Host "  커서 경로 $($scheme.Files.Count)개 <- $root  [$kind]"

    if (-not (Test-Path $AccessKey)) { New-Item -Path $AccessKey -Force | Out-Null }
    $ct = $StyleToCursorType[$Style]
    Set-ItemProperty -Path $AccessKey -Name 'CursorType' -Value $ct -Type DWord
    Write-Host "  CursorType <- $ct"

    if ($Size -gt 0) {
        Set-ItemProperty -Path $CursorsKey -Name 'CursorBaseSize' -Value $Size -Type DWord
        $idx = [int][Math]::Round(($Size - 32) / 16) + 1
        if ($idx -lt 1) { $idx = 1 }; if ($idx -gt 15) { $idx = 15 }
        Set-ItemProperty -Path $AccessKey -Name 'CursorSize' -Value $idx -Type DWord
        Write-Host "  CursorBaseSize <- $Size,  CursorSize <- $idx"
    }

    if ($Color -ne '') { Set-CursorColorValue }

    Write-Host ""
    Invoke-CursorRefresh | Out-Null
    Start-Sleep -Milliseconds 500
    Show-ArrowStamp '적용 후'

    Write-Host ""
    Write-Host "  >>> 지금 마우스를 움직여보세요. 커서가 '$Style' 스타일로 바뀌었습니까?" -ForegroundColor White
    Write-Host "  원래대로: -Mode Restore" -ForegroundColor DarkGray
    Write-Host ""
}

# --- Backup / Restore ---------------------------------------------------------
function Save-Backup {
    if (Test-Path $BackupFile) {
        Write-Host "  기존 백업 유지: $BackupFile" -ForegroundColor DarkGray
        return
    }
    $snap = Get-Snapshot
    $snap | ConvertTo-Json -Depth 6 | Set-Content -Path $BackupFile -Encoding UTF8
    Write-Host "  백업 저장: $BackupFile" -ForegroundColor Green
}

function Restore-Section($path, $backupSection) {
    if (-not (Test-Path $path)) { New-Item -Path $path -Force | Out-Null }

    $wanted = @{}
    if ($null -ne $backupSection) {
        foreach ($p in $backupSection.PSObject.Properties) { $wanted[$p.Name] = $p.Value }
    }

    # 1) 백업에 있던 값을 원래 타입 그대로 되돌린다
    foreach ($name in $wanted.Keys) {
        $entry = $wanted[$name]
        $kind  = "$($entry.Kind)"
        $value = $entry.Value
        switch ($kind) {
            'Binary'      { $value = [byte[]]@($value) }
            'MultiString' { $value = [string[]]@($value) }
        }
        if ($kind -eq 'Unknown' -or $kind -eq 'None' -or $kind -eq '') {
            Set-ItemProperty -Path $path -Name $name -Value $value
        } else {
            Set-ItemProperty -Path $path -Name $name -Value $value -Type $kind
        }
        Write-Host "  복원: $name = $value"
    }

    # 2) 백업 이후에 새로 생긴 값은 지운다 (원래 없던 값이 남아 있으면 복원이 안 된 것과 같음)
    $current = Get-KeyValues $path
    foreach ($name in @($current.Keys)) {
        if ($wanted.ContainsKey($name)) { continue }
        $realName = if ($name -eq '(default)') { '(default)' } else { $name }
        Remove-ItemProperty -Path $path -Name $realName -ErrorAction SilentlyContinue
        Write-Host "  삭제: $name (백업 시점에 없던 값)" -ForegroundColor DarkYellow
    }
}

function Restore-Backup {
    if (-not (Test-Path $BackupFile)) {
        Write-Host "  백업 파일이 없습니다: $BackupFile" -ForegroundColor Red
        return
    }
    Write-Host ""
    Write-Host "=== 복원 ===" -ForegroundColor Cyan
    $snap = Get-Content -Path $BackupFile -Raw -Encoding UTF8 | ConvertFrom-Json

    Restore-Section $CursorsKey $snap.Cursors
    Restore-Section $AccessKey  $snap.Accessibility

    Write-Host ""
    Invoke-CursorRefresh | Out-Null
    Write-Host ""
    Write-Host "  커서가 원래대로 안 돌아오면 로그오프 후 재로그인하세요." -ForegroundColor DarkGray
    Write-Host ""
}

# --- 진입점 -------------------------------------------------------------------
try {
    switch ($Mode) {
        'Show'    { Show-Current }
        'Watch'   { Save-Backup; Start-Watch }
        'Apply'   { Save-Backup; Set-CursorValues }
        'ApplyScheme' { Save-Backup; Set-CursorScheme }
        'Files'   { Show-EoaFiles }
        'Refresh'       { Invoke-CursorRefresh | Out-Null }
        'RefreshMatrix' { Invoke-RefreshMatrix }
        'SetCursor'     { Invoke-SetSystemCursor }
        'Backup'  { Save-Backup }
        'Restore' { Restore-Backup }
    }
} finally {
    if ($script:Transcribing) { try { Stop-Transcript | Out-Null } catch { } }
}
