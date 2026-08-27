# Customize_Cursor

윈도우 마우스 커서의 **크기**와 **색상**을 빠르게 바꾸는 초경량 로컬 프로그램.

- 기능은 크기 조절, 색상 조절, 프리셋 2개. 그 이상은 만들지 않는다.
- 설치 불필요, 관리자 권한 불필요 (`HKCU`만 건드림).

## 현재 단계

레지스트리 방식(방식 A)이 성립하는지 검증 중. `cursor-probe.ps1`이 그 도구다.

---

## 검증 완료된 사실

Windows 10 Home 25H2 / build 26200.9168 에서 Watch 모드로 직접 확인.

### 크기

| 슬라이더 | 1 | 2 | 3 | 4 | … | 15 |
|---|---|---|---|---|---|---|
| `HKCU\Control Panel\Cursors\CursorBaseSize` | 32 | 48 | 64 | 80 | … | 256 |
| `HKCU\Software\Microsoft\Accessibility\CursorSize` | 1 | 2 | 3 | 4 | … | 15 |

`CursorBaseSize = 32 + 16 × (슬라이더 - 1)`. 두 값이 함께 기록된다.

### 색상 종류 — `HKCU\Software\Microsoft\Accessibility\CursorType`

| 값 | 의미 | 그때 설정되는 커서 구성표 |
|---|---|---|
| `0` | 흰색 (기본) | `Windows Aero` — `%SystemRoot%\cursors\aero_*.cur` |
| `1` | 검정 | `Windows Black` — `%SystemRoot%\cursors\*_r.cur` |
| `2` | 반전 | `Windows Inverted` — `%SystemRoot%\cursors\*_i.cur` |
| `6` | **사용자 지정 색** | `Windows Aero` — `%LOCALAPPDATA%\Microsoft\Windows\Cursors\*_eoa.cur` |

`3`은 설정 앱의 추천 색상 스와치를 눌렀을 때 관찰됐다. 우리가 쓸 값은 **6**이다.

### 색상 값 — `HKCU\Software\Microsoft\Accessibility\CursorColor`

**COLORREF (`0x00BBGGRR`)** 확정. 순수 빨강 `#FF0000` → `0x000000FF`.

```
dword = (B << 16) | (G << 8) | R
```

---

## 적용 테스트 결과 (2026-08-27)

### 색칠은 레지스트리가 하지 않는다

색상을 바꾸는 순간 윈도우는 커서 경로 자체를 갈아치운다.

```
Cursors\Arrow : C:\WINDOWS\cursors\aero_arrow.cur
             -> C:\Users\<사용자>\AppData\Local\Microsoft\Windows\Cursors\arrow_eoa.cur
```

**윈도우가 색칠된 `.cur` 파일을 직접 생성해서** `%LOCALAPPDATA%`에 깔고 경로를 거기로 돌린다. `CursorColor`는 화면에 직접 반영되는 값이 아니라 그 파일을 만들 때 참조하는 입력값이다.

### 무엇이 되고 무엇이 안 되는가

레지스트리에 값을 쓰고 `SystemParametersInfo(SPI_SETCURSORS)`를 호출한 결과:

| 시도 | 결과 | 근거 |
|---|---|---|
| 커서 경로(`Cursors\Arrow` 등) 교체 → 흑/백/반전 | **작동** | `ApplyScheme -Style Black` 실행 후 커서가 검정으로 바뀜 |
| `CursorColor` 변경 → 임의 색상 | **작동 안 함** | 빨강→파랑으로 썼으나 화면은 빨강 그대로. `*_eoa.cur` 수정 시각도 변하지 않음 (재생성 안 됨) |
| `CursorBaseSize` 변경 → 크기 | **작동 안 함** | 32→96, 32→64 두 번 모두 화면 크기 그대로 |

`SPI_SETCURSORS`는 **경로가 가리키는 파일을 다시 읽어올 뿐**이다. `CursorBaseSize`를 재적용하지도, `*_eoa.cur`을 재생성하지도 않는다. 그 둘은 설정 앱 내부에서만 일어나는 동작으로 보인다.

### 주의: SPI_SETCURSORS 의 반환값을 믿지 말 것

`SPIF_UPDATEINIFILE`을 함께 넘기면 **반환값이 `False`인데도 커서 갱신은 실제로 수행된다**(`LastError`는 0). 흑/백/반전 전환이 성공한 실행에서도 반환값은 `False`였다. 반환값만 보고 실패로 판단하면 안 된다.

### 남은 확인 사항

크기 조절이 안 되면 이 프로그램의 존재 의의가 절반 날아간다. 두 가지를 확인 중이다.

1. `-Mode RefreshMatrix` — 플래그 조합(0x00/0x01/0x02/0x03)에 따라 결과가 달라지는가
2. `-Mode SetCursor -Size N` — `LoadImage`로 `.cur`을 원하는 픽셀 크기로 읽어 `SetSystemCursor`로 올리면 크기가 바뀌는가

2번이 되면 크기 조절은 이 경로로 구현한다. 임의 색상도 결국 색칠한 `.cur`을 직접 만들어 같은 API로 올리는 방식이 된다.

---

## cursor-probe.ps1 사용법

윈도우 PC에서 PowerShell 창을 열고 이 폴더로 이동. 관리자 권한 불필요.

| 모드 | 하는 일 |
|---|---|
| `Show` | 현재 레지스트리 값 + OS 빌드 정보 출력 |
| `Watch` | 설정 앱을 조작하는 동안 변하는 값을 실시간 관찰 |
| `Files` | 윈도우가 생성한 `*_eoa.cur` 파일 목록과 마지막 수정 시각 |
| `Apply` | `CursorBaseSize` / `CursorType` / `CursorColor`를 직접 쓰고 `SPI_SETCURSORS` 호출 |
| `ApplyScheme` | 위에 더해 **커서 경로 17개까지** 직접 써넣음 (`-Style White\|Black\|Inverted\|Custom`) |
| `Refresh` | `SPI_SETCURSORS`만 호출 (SetCursor 되돌리기에도 사용) |
| `RefreshMatrix` | `SPI_SETCURSORS`를 플래그 4종으로 호출하고 반환값/LastError 비교 |
| `SetCursor` | `LoadImage` + `SetSystemCursor`로 화살표를 지정 픽셀 크기로 직접 교체 (`-Size N`) |
| `Backup` / `Restore` | 백업 / 복구 |

```powershell
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Show
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Watch
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Files
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Apply -Size 96 -Color "#0000FF" -Type 6
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode ApplyScheme -Style Black -Size 64
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode RefreshMatrix
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode SetCursor -Size 192
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Restore
```

### 백업과 복구

`Watch` / `Apply` / `ApplyScheme` 첫 실행 시 `cursor-backup.json`이 자동 생성된다. 값과 **레지스트리 타입까지** 기록하고, 백업 시점에 없던 값은 복원할 때 삭제한다.

> 이미 백업 파일이 있으면 덮어쓰지 않는다. 망가진 상태를 "원본"으로 덮어쓰는 사고를 막기 위해서다. 새로 뜨려면 파일을 지우고 다시 실행한다.

`Restore`로도 안 돌아오면 수동으로: 설정 → 접근성 → 마우스 포인터 및 터치 → 스타일 **흰색**, 크기 슬라이더 **맨 왼쪽**.

### 결과 공유

모든 실행 기록이 `cursor-probe-log.txt`에 누적된다.

> 스크립트는 커서가 실제로 바뀌었는지 알 수 없다. `SPI_SETCURSORS 호출 성공`은 API 반환값일 뿐이고, 로그오프해야 반영되는 상황에서도 똑같이 성공이라고 찍힌다. **화면 반영 여부는 사람이 눈으로 확인해야 한다.**

---

## 확정 후 계획

| 항목 | 결정 |
|---|---|
| 스택 | C# WinForms + **.NET Framework 4.8** (윈도우 기본 탑재라 런타임 설치 불필요, exe 100KB 안팎) |
| 범위 | 화살표 커서만 |
| 색상 | 프리셋 버튼 몇 개 + RGB 피커 |
| 실행 형태 | 창 하나 띄워서 조절 후 종료 (트레이 상주 없음) |
| 프리셋 | exe 옆 json 파일 |
| 배포 | 단일 exe |

> .NET 8 자체 포함 빌드는 exe가 60~70MB라 "가볍게"라는 목표와 맞지 않아 제외했다.
