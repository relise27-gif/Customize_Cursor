# Customize_Cursor

윈도우 마우스 커서의 **크기**와 **색상**을 빠르게 바꾸는 초경량 로컬 프로그램.

- 설치 불필요, 관리자 권한 불필요, 단일 exe
- 빌드에 Visual Studio나 .NET SDK가 필요 없다 — 윈도우에 기본 포함된 컴파일러를 쓴다

## 빌드

```cmd
git clone https://github.com/relise27-gif/Customize_Cursor.git
cd Customize_Cursor
build.cmd
```

`CursorTool.exe`가 만들어진다. `%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe`를 쓰므로 윈도우 10/11이면 추가 설치가 없다. 그래서 소스는 **C# 5 문법만** 사용한다 (문자열 보간, null 조건 연산자 등 금지).

## 사용

`CursorTool.exe`를 실행하면 창 하나가 뜬다.

| 기능 | 설명 |
|---|---|
| 크기 | 32~256px, 16px 단위 (윈도우 설정의 1~15단계와 같은 값) |
| 색상 | 프리셋 8종 + 직접 선택(RGB 피커) + **기본**(윈도우 커서 그대로) |
| 프리셋 | 2칸. 현재 설정을 저장하고 한 번에 불러온다 |
| 윈도우 기본으로 | 원래 커서로 즉시 복구 |
| 윈도우 시작 시 자동 적용 | 로그온할 때 설정을 다시 적용한다 |

설정은 `cursor-settings.txt`에 저장된다. 사람이 읽고 고칠 수 있는 형식이다.

```
size=96
color=#FF0000        # 또는 system
autostart=1
preset1=96,#FF0000
preset2=160,system
```

### 설정 파일 위치

기본은 **exe 옆**이다. 들고 다니는 프로그램이라 설정도 같이 따라가는 편이 낫기 때문이다.

`C:\Program Files\`처럼 쓸 수 없는 곳에 두면 **`%LOCALAPPDATA%\CustomizeCursor\`로 조용히 옮겨 간다.** 적용할 때마다 경고창을 띄우는 것보다 낫기 때문이다. 폴더는 쓸 수 있는데 설정 파일만 읽기 전용인 경우에도 마찬가지로 넘어간다.

읽을 때는 저장 위치를 먼저 보고, 없으면 exe 옆을 본다. exe와 함께 배포한 설정 파일을 첫 실행에서 읽기 위해서다.

## 다른 사람에게 전달하기

**`CursorTool.exe` 하나만 주면 된다.** `src/`와 `build.cmd`는 빌드용이라 필요 없고, .NET Framework 4.8은 윈도우 10/11에 기본 탑재라 런타임 설치도 필요 없다. `cursor-settings.txt`와 `arrow.cur`은 실행 중에 알아서 만들어진다.

- 서명된 exe가 아니라 SmartScreen 경고가 뜬다. **추가 정보 → 실행**을 눌러야 한다
- 메신저·메일이 `.exe` 첨부를 막는 경우가 많으니 zip으로 압축해서 보내는 편이 낫다
- 프리셋도 함께 주려면 `cursor-settings.txt`를 같이 넣는다. 이때 `autostart=0`으로 바꿔 주는 편이 낫다 — 자동 시작은 각자 선택할 일이다
- **윈도우 시작 시 자동 적용**은 그 시점의 exe 전체 경로를 레지스트리에 등록한다. exe를 옮기면 동작하지 않으므로, 옮긴 뒤 체크를 껐다 켜야 한다

### 적용 범위

- **화살표 커서**: 크기 + 색상
- **나머지 커서**(글자 입력, 로딩, 크기 조절 등): 크기만. 색은 건드리지 않는다
- 레지스트리에 파일 경로가 비어 있는 커서(윈도우 내장 기본값)는 건너뛴다

화살표만 커지면 글자 입력 커서 등이 그대로 작아서 어색하기 때문에 크기는 전체에 적용한다.

### 알아둘 것

`SetSystemCursor`로 바꾼 커서는 **로그오프하면 사라진다.** 재부팅 후에도 유지하려면 **윈도우 시작 시 자동 적용**을 켜야 한다. 이 옵션은 `HKCU\...\CurrentVersion\Run`에 `CursorTool.exe /apply`를 등록하고, 그 모드는 창 없이 설정을 적용한 뒤 바로 종료한다.

---

## 왜 이렇게 만들었나 — 검증 기록

레지스트리 값만 바꾸면 될 거라 예상했지만, **실제로 확인해보니 그 방식으로는 크기 조절이 안 됐다.** 그 과정이 `cursor-probe.ps1`에 남아 있다.

검증 환경: Windows 10 Home 25H2 / build 26200.9168

### 레지스트리 매핑 (확인 완료)

| 항목 | 위치 | 값 |
|---|---|---|
| 크기 | `HKCU\Control Panel\Cursors\CursorBaseSize` | `32 + 16 × (슬라이더 - 1)`, 32~256 |
| 크기(인덱스) | `HKCU\Software\Microsoft\Accessibility\CursorSize` | 1~15 |
| 색상 종류 | `HKCU\Software\Microsoft\Accessibility\CursorType` | 0=흰색, 1=검정, 2=반전, 6=사용자 지정 |
| 색상 값 | `HKCU\Software\Microsoft\Accessibility\CursorColor` | COLORREF `0x00BBGGRR`. `#FF0000` → `0x000000FF` |

### 무엇이 되고 무엇이 안 되는가

레지스트리에 값을 쓰고 `SystemParametersInfo(SPI_SETCURSORS)`를 호출한 결과:

| 시도 | 결과 |
|---|---|
| 커서 경로(`Cursors\Arrow` 등) 교체 → 흑/백/반전 | **작동** |
| `CursorColor` 변경 → 임의 색상 | **작동 안 함** |
| `CursorBaseSize` 변경 → 크기 | **작동 안 함** |
| `LoadImage`(픽셀 크기 지정) + `SetSystemCursor` | **작동** ← 이 방식을 채택 |

`SPI_SETCURSORS`는 **경로가 가리키는 파일을 다시 읽어올 뿐**이다. `CursorBaseSize`를 재적용하지도, 색칠된 커서 파일을 재생성하지도 않는다.

### 색칠은 레지스트리가 하지 않는다

설정 앱에서 색을 바꾸면 윈도우는 색칠된 `.cur` 파일을 직접 만들어 깔고 경로를 거기로 돌린다.

```
Cursors\Arrow : C:\WINDOWS\cursors\aero_arrow.cur
             -> C:\Users\<사용자>\AppData\Local\Microsoft\Windows\Cursors\arrow_eoa.cur
```

`CursorColor`는 화면에 직접 반영되는 값이 아니라 그 파일을 만들 때 참조하는 입력값이다. 그리고 그 재생성을 외부에서 촉발하는 방법을 찾지 못했다. 그래서 이 프로그램은 **색칠한 화살표를 직접 그려서 `.cur`로 만들고** 같은 API로 올린다.

### 함정: SPI_SETCURSORS 의 반환값

`SPIF_UPDATEINIFILE`(0x01)을 함께 넘기면 **반환값이 `False`인데도 커서 갱신은 실제로 수행된다**(`LastError`는 0). 플래그별 반환값:

| flags | 반환 |
|---|---|
| `0x00` 없음 | True |
| `0x01` UPDATEINIFILE | **False** |
| `0x02` SENDCHANGE | True |
| `0x03` 둘 다 | **False** |

반환값만 보고 실패로 판단하면 안 된다. 이 프로그램은 `SPIF_SENDCHANGE`만 쓴다.

---

## cursor-probe.ps1

레지스트리 동작을 조사하는 데 쓴 스크립트. 앱과는 별개이며, 다른 윈도우 버전에서 동작이 다른지 확인할 때 다시 쓸 수 있다.

| 모드 | 하는 일 |
|---|---|
| `Show` | 현재 레지스트리 값 + OS 빌드 정보 |
| `Watch` | 설정 앱을 조작하는 동안 변하는 값을 실시간 관찰 |
| `Files` | 윈도우가 생성한 `*_eoa.cur` 목록과 수정 시각 |
| `Apply` | `CursorBaseSize`/`CursorType`/`CursorColor`를 쓰고 새로고침 |
| `ApplyScheme` | 커서 경로 17개를 스타일별로 직접 써넣음 (`-Style White\|Black\|Inverted\|Custom`) |
| `RefreshMatrix` | `SPI_SETCURSORS`를 플래그 4종으로 호출하고 반환값 비교 |
| `SetCursor` | `LoadImage` + `SetSystemCursor`로 화살표를 지정 픽셀 크기로 교체 |
| `Refresh` | `SPI_SETCURSORS`만 호출 (되돌리기용) |
| `Backup` / `Restore` | 백업 / 복구 |

```powershell
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Show
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Watch
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode SetCursor -Size 192
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Restore
```

`Watch`/`Apply`/`ApplyScheme` 첫 실행 시 `cursor-backup.json`이 만들어진다. 값과 레지스트리 타입까지 기록하고, 백업 시점에 없던 값은 복원할 때 삭제한다. 이미 백업 파일이 있으면 덮어쓰지 않는다.

실행 기록은 `cursor-probe-log.txt`에 누적된다.
