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
   powershell -ExecutionPolicy Bypass -File .\cursor-probe.ps1 -Mode Restore

 관리자 권한 불필요 (HKCU만 건드림)
 실행 기록은 cursor-probe-log.txt 에 누적됩니다. 그 파일을 그대로 붙여넣으면 됩니다.
================================================================================
#>

param(
    [ValidateSet('Show', 'Watch', 'Apply', 'Refresh', 'Backup', 'Restore')]
    [string]$Mode = 'Show',

    [int]$Size = 0,          # CursorBaseSize. 32 = 기본. 설정 슬라이더 1~15 => 32~256
    [string]$Color = '',     # "#RRGGBB"
    [int]$Type = -1,         # CursorType. 값 의미는 Watch 모드로 직접 알아낼 것
    [switch]$RgbOrder,       # 색상을 COLORREF(BGR) 대신 0x00RRGGBB 순서로 기록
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
'@
}

$SPI_SETCURSORS      = 0x0057
$SPIF_UPDATEINIFILE  = 0x01
$SPIF_SENDCHANGE     = 0x02

function Invoke-CursorRefresh {
    $flags = $SPIF_UPDATEINIFILE -bor $SPIF_SENDCHANGE
    $ok = [Win32.Spi]::SystemParametersInfo($SPI_SETCURSORS, 0, [IntPtr]::Zero, $flags)
    $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    if ($ok) {
        Write-Host "  SPI_SETCURSORS 호출 성공 (반환값일 뿐, 화면 반영 여부는 눈으로 확인해야 함)" -ForegroundColor Green
    } else {
        Write-Host "  SPI_SETCURSORS 실패 (Win32 error $err)" -ForegroundColor Red
    }
    return $ok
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

    if ($Color -ne '') {
        $hex = $Color.TrimStart('#')
        if ($hex.Length -ne 6) { throw "Color는 #RRGGBB 형식이어야 합니다." }
        $r = [Convert]::ToInt32($hex.Substring(0, 2), 16)
        $g = [Convert]::ToInt32($hex.Substring(2, 2), 16)
        $b = [Convert]::ToInt32($hex.Substring(4, 2), 16)

        if ($RgbOrder) {
            $dword = ($r -shl 16) -bor ($g -shl 8) -bor $b        # 0x00RRGGBB
            $order = '0x00RRGGBB'
        } else {
            $dword = ($b -shl 16) -bor ($g -shl 8) -bor $r        # COLORREF = 0x00BBGGRR
            $order = 'COLORREF (0x00BBGGRR)'
        }

        Set-ItemProperty -Path $AccessKey -Name 'CursorColor' -Value $dword -Type DWord
        Write-Host ("  CursorColor <- 0x{0:X8}  [$order 순서로 기록]" -f $dword)
    }

    Write-Host ""
    Invoke-CursorRefresh | Out-Null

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
        'Refresh' { Invoke-CursorRefresh | Out-Null }
        'Backup'  { Save-Backup }
        'Restore' { Restore-Backup }
    }
} finally {
    if ($script:Transcribing) { try { Stop-Transcript | Out-Null } catch { } }
}
