# Customize_Cursor

윈도우 마우스 커서의 **크기**와 **색상**을 빠르게 바꾸는 초경량 로컬 프로그램.

- 기능은 크기 조절, 색상 조절, 프리셋 2개. 그 이상은 만들지 않는다.
- 설치 불필요, 관리자 권한 불필요 (`HKCU`만 건드림).

## 현재 단계: 레지스트리 방식 검증

아직 앱 코드는 없다. **먼저 확인해야 할 것이 하나 있고, 그 결과에 따라 설계가 통째로 갈린다.**

> 레지스트리 값을 바꾼 뒤 `SystemParametersInfo(SPI_SETCURSORS)` 호출만으로
> 재로그인 없이 화면에 즉시 반영되는가?

| 결과 | 다음 단계 |
|---|---|
| 즉시 반영됨 | **방식 A 확정.** 레지스트리 값 3개 쓰고 새로고침 신호 보내는 게 전부. WinForms 껍데기만 씌우면 끝 |
| 로그오프해야 반영됨 | **방식 B로 전환.** `.cur` 파일을 직접 생성해서 `SetSystemCursor`로 교체. 난이도가 확 올라감 |

`cursor-probe.ps1`이 이걸 확인하기 위한 스크립트다.

### 건드리는 레지스트리

| 항목 | 위치 | 확실도 |
|---|---|---|
| 크기 | `HKCU\Control Panel\Cursors\CursorBaseSize` | 기본 32, 슬라이더 1~15가 32~256에 대응 (16씩 증가) — 비교적 확실 |
| 색상 종류 | `HKCU\Software\Microsoft\Accessibility\CursorType` | **값 매핑 미검증** |
| 색상 값 | `HKCU\Software\Microsoft\Accessibility\CursorColor` | **바이트 순서 미검증** (COLORREF = `0x00BBGGRR`로 추정) |

접근성 쪽 경로는 마이크로소프트 공식 문서에 없는 미문서화 영역이라, Watch 모드로 직접 알아내야 한다.

---

## 검증 순서

윈도우 PC에서 PowerShell 창을 열고 이 폴더로 이동한 뒤 진행한다. 관리자 권한은 필요 없다.

### 1단계 — 현재 상태 확인

```powershell
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Show
```

Accessibility 키에 값이 아예 없다고 나와도 정상이다. 접근성 커서 설정을 한 번도 안 건드린 상태일 뿐이니 그대로 2단계로 간다.

### 2단계 — 값 매핑 알아내기 (핵심)

```powershell
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Watch
```

설정 앱이 자동으로 열린다. 아래를 순서대로 해보면 바뀌는 레지스트리 값이 실시간으로 찍힌다.

1. **크기 슬라이더를 1 → 15까지** 천천히 끌어본다 → `CursorBaseSize`가 실제로 어떤 숫자로 변하는지 확인
2. **색상을 흰색 → 검정 → 반전 → 사용자 지정** 순으로 눌러본다 → 각각 `CursorType`이 몇인지 확인. **'사용자 지정'일 때의 값을 꼭 메모**
3. 사용자 지정에서 **순수 빨강(`#FF0000`)** 을 고른다 → `CursorColor`가
   - `0x000000FF`이면 COLORREF(BGR) 저장
   - `0x00FF0000`이면 RGB 직접 저장

끝나면 `Ctrl+C`로 종료.

### 3단계 — 즉시 반영 테스트 (성패가 갈리는 지점)

2단계에서 알아낸 사용자 지정 `CursorType` 값을 넣는다.

```powershell
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Apply -Size 96 -Color "#FF0000" -Type <2단계에서 알아낸 값>
```

**설정 앱은 반드시 닫고 실행한다.** 열려 있으면 설정 앱이 값을 되돌려 쓸 수 있다.

2단계에서 바이트 순서가 RGB 직접 저장으로 나왔다면 `-RgbOrder` 스위치를 붙인다.

### 4단계 — 복구

```powershell
powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Restore
```

Watch / Apply를 처음 실행할 때 `cursor-backup.json`이 자동으로 만들어진다. 값과 **타입까지** 기록하고, 백업 시점에 없던 값은 복원할 때 지운다.

> 백업을 새로 뜨고 싶으면 `cursor-backup.json`을 지우고 다시 실행한다. 이미 파일이 있으면 덮어쓰지 않는다 — 망가진 상태를 "원본"으로 덮어쓰는 사고를 막기 위해서다.

---

## 결과 해석

| 증상 | 의미 |
|---|---|
| 마우스가 즉시 커지고 빨개짐 | **방식 A 확정.** 남은 건 WinForms 껍데기뿐 |
| 크기만 바뀌고 색은 안 바뀜 | `CursorType` 값이 틀림. 2단계 로그 다시 확인 |
| 색이 파랗게 나옴 | 바이트 순서가 반대. `-RgbOrder`를 붙여서 재시도 |
| 둘 다 안 바뀌는데 로그오프하면 바뀜 | **방식 B로 전환.** 설계를 다시 짜야 함 |

## 결과 공유 방법

모든 실행 기록이 **`cursor-probe-log.txt`** 에 누적된다. 이 파일 내용을 그대로 붙여넣으면 된다. 여기에 **눈으로 본 결과**를 한 줄 덧붙인다.

> 스크립트는 커서가 실제로 바뀌었는지 알 수 없다. `SPI_SETCURSORS 호출 성공`은 API 반환값일 뿐이고, 로그오프해야만 반영되는 상황에서도 똑같이 성공이라고 찍힌다. **화면 반영 여부는 사람이 눈으로 확인해야 한다.**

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
