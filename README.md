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

## 검증 중 발견한 것: 색칠은 레지스트리가 하지 않는다

색상을 바꾸는 순간 윈도우는 커서 경로 자체를 갈아치운다.

```
Cursors\Arrow : C:\WINDOWS\cursors\aero_arrow.cur
             -> C:\Users\<사용자>\AppData\Local\Microsoft\Windows\Cursors\arrow_eoa.cur
```

즉 **윈도우가 색칠된 `.cur` 파일을 직접 생성해서** `%LOCALAPPDATA%`에 깔고, 커서 경로를 거기로 돌린다. `CursorColor`는 화면에 직접 반영되는 값이 아니라 **그 파일을 만들 때 참조하는 입력값**일 가능성이 크다.

이게 사실이면 `CursorColor`만 바꾸고 `SPI_SETCURSORS`를 호출해봐야 `arrow_eoa.cur`이 옛날 색 그대로라 화면은 안 변한다. 반대로 크기(`CursorBaseSize`)는 렌더링 시점에 스케일되므로 즉시 반영될 가능성이 높다. **크기와 색상의 답이 서로 다를 수 있다.**

남은 질문 세 가지:

1. `CursorBaseSize`를 쓰고 새로고침하면 크기가 즉시 바뀌는가?
2. `CursorColor`를 쓰고 새로고침하면 색이 즉시 바뀌는가? (= `*_eoa.cur`이 재생성되는가?)
3. 커서 경로(`Cursors\Arrow` 등)까지 직접 써넣으면 흑/백/반전 전환은 즉시 되는가?

`-Mode Apply`, `-Mode Files`, `-Mode ApplyScheme`가 각각 이걸 확인한다.

### 결과에 따른 설계

| 1 | 2 | 3 | 결론 |
|---|---|---|---|
| O | O | — | **방식 A 완승.** 레지스트리 값만 쓰면 끝 |
| O | X | O | **하이브리드.** 크기 + 흑/백/반전은 레지스트리, 임의 색상만 `.cur` 직접 생성 |
| O | X | X | 크기만 레지스트리, 색상 전체를 `.cur` 생성으로 (방식 B) |
| X | X | X | 전부 방식 B. 재로그인 없이는 불가능하면 프로젝트 재검토 |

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
| `Refresh` | `SPI_SETCURSORS`만 호출 |
| `Backup` / `Restore` | 백업 / 복구 |

```powershell
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Show
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Watch
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Files
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Apply -Size 96 -Color "#0000FF" -Type 6
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode ApplyScheme -Style Black -Size 64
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
