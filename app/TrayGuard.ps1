#Requires -Version 5.1
# TrayGuard.ps1 — Тихий фоновый агент PC-Helper v6.3 в трее возле часов.
# Поддерживает индивидуальные профили мощности для разных игр:
#   Max   = Полная мощь (GTA V / Majestic RP)
#   Quiet = Средний тихий игровой (Dead by Daylight)
#   Light = Лёгкий бесшумный (Roblox)
#   Off   = Игнорировать игру

Set-StrictMode -Version Latest
$ErrorActionPreference = 'SilentlyContinue'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# Защита от двойного запуска агента
$createdNew = $false
$script:Mutex = New-Object System.Threading.Mutex($true, 'Global\PCHelper_TrayGuard_v6', [ref]$createdNew)
if (-not $createdNew) {
    exit 0
}

$script:AppDir     = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:RootDir    = Split-Path -Parent $script:AppDir
$script:ConfigPath = Join-Path $script:RootDir 'guard_config.json'
$script:WeeklyPath = Join-Path $script:RootDir 'last_weekly_clean.txt'

. (Join-Path $script:AppDir 'RamCleaner.ps1')
. (Join-Path $script:AppDir 'Updater.ps1')
. (Join-Path $script:AppDir 'GameProfiles.ps1')

if (-not ('PCHelper.TimerRes' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace PCHelper
{
    public static class TimerRes
    {
        [DllImport("ntdll.dll", SetLastError = true)]
        private static extern int NtSetTimerResolution(uint DesiredResolution, bool SetResolution, out uint CurrentResolution);

        public static bool SetGamingTimer(bool enable)
        {
            uint current;
            int res = NtSetTimerResolution(10000, enable, out current);
            return res == 0;
        }
    }
}
'@
}

function Get-DefaultGameProfiles {
    return @(
        [PSCustomObject]@{
            Id        = 'Majestic'
            Name      = 'GTA V / Majestic RP'
            Processes = @('GTA5', 'GTA5_Enhanced', 'ragemp_v', 'altv')
            Profile   = 'Max'
        },
        [PSCustomObject]@{
            Id        = 'DBD'
            Name      = 'Dead by Daylight'
            Processes = @('DeadByDaylight-Win64-Shipping', 'DeadByDaylight-EGS-Shipping', 'DeadByDaylight-WinGDK-Shipping', 'DeadByDaylight')
            Profile   = 'Quiet'
        },
        [PSCustomObject]@{
            Id        = 'Roblox'
            Name      = 'Roblox'
            Processes = @('RobloxPlayerBeta')
            Profile   = 'Light'
        }
    )
}

function Get-GuardConfig {
    $night = $false
    $games = Get-DefaultGameProfiles
    if (Test-Path -LiteralPath $script:ConfigPath) {
        try {
            $obj = Get-Content -LiteralPath $script:ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($null -ne $obj) {
                if ($obj.PSObject.Properties.Name -contains 'NightQuietMode') {
                    $night = [bool]$obj.NightQuietMode
                }
                if ($obj.PSObject.Properties.Name -contains 'Games' -and $obj.Games) {
                    $loaded = @($obj.Games)
                    if ($loaded.Count -gt 0) { $games = $loaded }
                }
            }
        } catch {}
    }
    return [PSCustomObject]@{
        NightQuietMode = $night
        Games          = $games
    }
}

function Save-GuardConfig {
    param($ConfigObj)
    try {
        $json = ($ConfigObj | ConvertTo-Json -Depth 6)
        [System.IO.File]::WriteAllText($script:ConfigPath, $json, [System.Text.UTF8Encoding]::new($false))
    } catch {}
}

function New-TrayCircleIcon {
    param([string]$HexColor)
    $bmp = New-Object System.Drawing.Bitmap(32, 32)
    $g   = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::Transparent)

    $bgColor   = [System.Drawing.ColorTranslator]::FromHtml($HexColor)
    $bgBrush   = New-Object System.Drawing.SolidBrush($bgColor)
    $borderPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(220, 15, 23, 42), 2.5)
    $g.FillEllipse($bgBrush, 3, 3, 26, 26)
    $g.DrawEllipse($borderPen, 3, 3, 26, 26)

    $fgBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(245, 255, 255, 255))
    $pts = [System.Drawing.Point[]]@(
        (New-Object System.Drawing.Point(18, 7)),
        (New-Object System.Drawing.Point(11, 17)),
        (New-Object System.Drawing.Point(16, 17)),
        (New-Object System.Drawing.Point(14, 25)),
        (New-Object System.Drawing.Point(21, 15)),
        (New-Object System.Drawing.Point(16, 15))
    )
    $g.FillPolygon($fgBrush, $pts)

    $hIcon = $bmp.GetHicon()
    $icon  = [System.Drawing.Icon]::FromHandle($hIcon).Clone()
    $fgBrush.Dispose(); $bgBrush.Dispose(); $borderPen.Dispose(); $g.Dispose(); $bmp.Dispose()
    return $icon
}

function Get-GamePowerSchemeGuid {
    $ultGuid = 'e9a42b02-d5df-448d-aa00-03f14749eb61'
    $hpGuid  = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
    $schemes = (powercfg /list 2>$null) -join "`n"
    if ($schemes -match '([0-9a-fA-F-]{36})\s+\((Максимальная|Ultimate)') { return $Matches[1] }
    $dup = (powercfg /duplicatescheme $ultGuid 2>$null) -join ' '
    if ($dup -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') { return $Matches[1] }
    if ($schemes -notmatch $hpGuid) { powercfg /duplicatescheme $hpGuid 2>$null | Out-Null }
    return $hpGuid
}

$script:BalancedGuid     = '381b4222-f694-41f0-9685-ff5bb260df2e'
$script:GamePowerGuid    = Get-GamePowerSchemeGuid
$script:Config           = Get-GuardConfig
$script:ConfigLastWrite  = if (Test-Path -LiteralPath $script:ConfigPath) { (Get-Item -LiteralPath $script:ConfigPath).LastWriteTimeUtc } else { [datetime]::MinValue }
$script:ActiveProfile    = 'Idle'   # Idle | Max | Quiet | Light
$script:ActiveGameName   = ''
$script:ManualOverride   = $false
$script:PausedServices   = New-Object System.Collections.ArrayList
$script:SessionPurges    = 0
$script:LastPurgeTime    = [datetime]::MinValue
$script:AutoDetectCache  = @{}

function Reload-ConfigIfChanged {
    if (Test-Path -LiteralPath $script:ConfigPath) {
        $lw = (Get-Item -LiteralPath $script:ConfigPath).LastWriteTimeUtc
        if ($lw -ne $script:ConfigLastWrite) {
            $script:ConfigLastWrite = $lw
            $script:Config = Get-GuardConfig
        }
    }
}

function Find-RunningConfiguredGame {
    $runningNames = @{}
    Get-Process -ErrorAction SilentlyContinue | ForEach-Object {
        $runningNames[$_.ProcessName.ToLowerInvariant()] = $true
    }
    $disabledProcs = New-Object System.Collections.ArrayList
    foreach ($g in @($script:Config.Games)) {
        if ($g.Profile -eq 'Off') {
            foreach ($p in @($g.Processes)) {
                if ($p) { [void]$disabledProcs.Add(([string]$p -replace '\.exe$', '').Trim().ToLowerInvariant()) }
            }
            continue
        }
        foreach ($p in @($g.Processes)) {
            if ([string]::IsNullOrWhiteSpace($p)) { continue }
            $clean = ([string]$p -replace '\.exe$', '').Trim().ToLowerInvariant()
            if ($runningNames.ContainsKey($clean)) {
                return $g
            }
        }
    }
    # Если из явного списка ничего не запущено — пробуем умный авто-детектор ЛЮБЫХ новых игр!
    return (Find-AutoDetectedUnknownGame -PidCache $script:AutoDetectCache -DisabledProcNames @($disabledProcs))
}

function Pause-BackgroundWinServices {
    if ($script:PausedServices.Count -gt 0) { return }
    foreach ($svcName in @('WSearch', 'wuauserv')) {
        try {
            $svc = Get-Service -Name $svcName -ErrorAction SilentlyContinue
            if ($svc -and $svc.Status -eq 'Running') {
                Stop-Service -Name $svcName -Force -ErrorAction SilentlyContinue
                [void]$script:PausedServices.Add($svcName)
            }
        } catch {}
    }
}

function Resume-BackgroundWinServices {
    foreach ($svcName in $script:PausedServices) {
        try { Start-Service -Name $svcName -ErrorAction SilentlyContinue } catch {}
    }
    $script:PausedServices.Clear()
}

function Apply-ActiveProfile {
    param(
        [ValidateSet('Idle', 'Max', 'Quiet', 'Light')]
        [string]$Profile,
        [string]$GameName = ''
    )

    # Глобальный «Ночной тихий» режим понижает Max -> Quiet
    $effective = $Profile
    if ($script:Config.NightQuietMode -and $effective -eq 'Max') {
        $effective = 'Quiet'
    }

    if ($effective -eq $script:ActiveProfile -and $GameName -eq $script:ActiveGameName) {
        return
    }

    $wasIdle = ($script:ActiveProfile -eq 'Idle')
    $script:ActiveProfile  = $effective
    $script:ActiveGameName = $GameName

    switch ($effective) {
        'Max' {
            # Полная мощь (Majestic RP / GTA V): 100% CPU, 0% парковки, таймер 1 мс, пауза служб, анти-сон, очистка ОЗУ
            powercfg /setactive $script:GamePowerGuid 2>$null | Out-Null
            powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR CPMINCORES 100 2>$null | Out-Null
            powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMIN 100 2>$null | Out-Null
            powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 100 2>$null | Out-Null
            powercfg /setacvalueindex SCHEME_CURRENT SUB_PCIEXPRESS ASPM 0 2>$null | Out-Null
            powercfg /change standby-timeout-ac 0 2>$null | Out-Null
            powercfg /change hibernate-timeout-ac 0 2>$null | Out-Null
            powercfg /change monitor-timeout-ac 0 2>$null | Out-Null
            powercfg /setacvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0 2>$null | Out-Null
            powercfg /setactive SCHEME_CURRENT 2>$null | Out-Null
            try { [void][PCHelper.TimerRes]::SetGamingTimer($true) } catch {}
            Pause-BackgroundWinServices
            if ($wasIdle) {
                $r = Invoke-StandbyMemoryPurge
                $script:LastPurgeTime = Get-Date
                if ($r.Success) { $script:SessionPurges++ }
            }
        }
        'Quiet' {
            # Средний тихий игровой (Dead by Daylight или Ночной режим): 99% CPU (без воя турбобуста!), таймер 1 мс, пауза служб, анти-сон
            powercfg /setactive $script:GamePowerGuid 2>$null | Out-Null
            powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR CPMINCORES 100 2>$null | Out-Null
            powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMIN 20 2>$null | Out-Null
            powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 99 2>$null | Out-Null
            powercfg /setacvalueindex SCHEME_CURRENT SUB_PCIEXPRESS ASPM 0 2>$null | Out-Null
            powercfg /change standby-timeout-ac 0 2>$null | Out-Null
            powercfg /change hibernate-timeout-ac 0 2>$null | Out-Null
            powercfg /change monitor-timeout-ac 0 2>$null | Out-Null
            powercfg /setactive SCHEME_CURRENT 2>$null | Out-Null
            try { [void][PCHelper.TimerRes]::SetGamingTimer($true) } catch {}
            Pause-BackgroundWinServices
            if ($wasIdle) {
                $r = Invoke-StandbyMemoryPurge
                $script:LastPurgeTime = Get-Date
                if ($r.Success) { $script:SessionPurges++ }
            }
        }
        'Light' {
            # Лёгкий игровой (Roblox): тихий, но бодрый — 0% парковки ядер, CPU 35-99%, таймер 1 мс, пауза обновлений, анти-сон
            powercfg /setactive $script:BalancedGuid 2>$null | Out-Null
            powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR CPMINCORES 100 2>$null | Out-Null
            powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMIN 35 2>$null | Out-Null
            powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 99 2>$null | Out-Null
            powercfg /change standby-timeout-ac 0 2>$null | Out-Null
            powercfg /change monitor-timeout-ac 0 2>$null | Out-Null
            powercfg /setactive SCHEME_CURRENT 2>$null | Out-Null
            try { [void][PCHelper.TimerRes]::SetGamingTimer($true) } catch {}
            Pause-BackgroundWinServices
            if ($wasIdle) {
                $r = Invoke-StandbyMemoryPurge
                $script:LastPurgeTime = Get-Date
                if ($r.Success) { $script:SessionPurges++ }
            }
        }
        'Idle' {
            # Обычный тихий ПК (YouTube / отдых)
            try { [void][PCHelper.TimerRes]::SetGamingTimer($false) } catch {}
            powercfg /setactive $script:BalancedGuid 2>$null | Out-Null
            powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMIN 5 2>$null | Out-Null
            powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 100 2>$null | Out-Null
            powercfg /change monitor-timeout-ac 15 2>$null | Out-Null
            powercfg /change standby-timeout-ac 30 2>$null | Out-Null
            powercfg /setactive SCHEME_CURRENT 2>$null | Out-Null
            Resume-BackgroundWinServices
        }
    }

    Update-TrayVisuals
}

function Invoke-WeeklyQuietCleanupIfDue {
    if ($script:ActiveProfile -ne 'Idle') { return }
    try {
        $needClean = $true
        if (Test-Path -LiteralPath $script:WeeklyPath) {
            $raw = (Get-Content -LiteralPath $script:WeeklyPath -Raw -ErrorAction SilentlyContinue).Trim()
            $dt = [datetime]::MinValue
            if ([datetime]::TryParse($raw, [ref]$dt)) {
                if (((Get-Date) - $dt).TotalDays -lt 7) { $needClean = $false }
            }
        }
        if (-not $needClean) { return }
        foreach ($folder in @($env:TEMP, "$env:ProgramData\Microsoft\Windows\WER\ReportArchive", "$env:LOCALAPPDATA\CrashDumps")) {
            if ([string]::IsNullOrWhiteSpace($folder) -or -not (Test-Path -LiteralPath $folder)) { continue }
            Get-ChildItem -LiteralPath $folder -File -Recurse -Force -ErrorAction SilentlyContinue |
                Where-Object { ((Get-Date) - $_.LastWriteTime).TotalHours -gt 24 } |
                ForEach-Object { try { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue } catch {} }
        }
        [System.IO.File]::WriteAllText($script:WeeklyPath, (Get-Date).ToString('o'), [System.Text.UTF8Encoding]::new($false))
    } catch {}
}

# --- Иконки и меню в трее ---
$script:IconIdle  = New-TrayCircleIcon -HexColor '#475569'  # Серо-синий: Тихий обычный
$script:IconMax   = New-TrayCircleIcon -HexColor '#10B981'  # Ярко-зелёный: Полная мощь (Majestic)
$script:IconQuiet = New-TrayCircleIcon -HexColor '#06B6D4'  # Бирюзовый: Средний тихий (DBD / Ночь)
$script:IconLight = New-TrayCircleIcon -HexColor '#3B82F6'  # Синий: Лёгкий бесшумный (Roblox)

$script:Notify = New-Object System.Windows.Forms.NotifyIcon
$script:Notify.Icon    = $script:IconIdle
$script:Notify.Visible = $true

$menu = New-Object System.Windows.Forms.ContextMenuStrip

$miStatus        = New-Object System.Windows.Forms.ToolStripMenuItem('Режим: Обычный (Тихий)')
$miStatus.Enabled = $false
$miDayMode       = New-Object System.Windows.Forms.ToolStripMenuItem('Дневной режим (по профилям игр)')
$miNightMode     = New-Object System.Windows.Forms.ToolStripMenuItem('Ночной режим (тише кулер CPU везде)')
$miPurgeNow      = New-Object System.Windows.Forms.ToolStripMenuItem('Очистить резервную ОЗУ сейчас')
$miCloseBrowsers = New-Object System.Windows.Forms.ToolStripMenuItem('Закрыть браузеры (освободить ОЗУ перед игрой)')
$miManualToggle  = New-Object System.Windows.Forms.ToolStripMenuItem('Включить Полную мощь вручную')
$miOpenUi        = New-Object System.Windows.Forms.ToolStripMenuItem('Открыть окно PC-Helper (профили игр)')
$miUpdate        = New-Object System.Windows.Forms.ToolStripMenuItem('Проверить обновления с GitHub')
$miExit          = New-Object System.Windows.Forms.ToolStripMenuItem('Выйти из трея (до перезагрузки)')

[void]$menu.Items.Add($miStatus)
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$menu.Items.Add($miDayMode)
[void]$menu.Items.Add($miNightMode)
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$menu.Items.Add($miPurgeNow)
[void]$menu.Items.Add($miCloseBrowsers)
[void]$menu.Items.Add($miManualToggle)
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$menu.Items.Add($miOpenUi)
[void]$menu.Items.Add($miUpdate)
[void]$menu.Items.Add($miExit)

$script:Notify.ContextMenuStrip = $menu

function Update-TrayVisuals {
    $snap = Get-RamStatusSnapshot
    $miDayMode.Checked   = (-not $script:Config.NightQuietMode)
    $miNightMode.Checked = $script:Config.NightQuietMode

    $gTitle = if ($script:ActiveGameName) { $script:ActiveGameName } else { 'Вручную' }
    switch ($script:ActiveProfile) {
        'Max' {
            $script:Notify.Icon = $script:IconMax
            $miStatus.Text = "Игра: $gTitle • Полная мощь"
            $tip = "PC-Helper: МАКС ($gTitle) • ОЗУ: $($snap.FreeGb)/$($snap.TotalGb) ГБ"
            $miManualToggle.Text = 'Вернуть Тихий режим вручную'
        }
        'Quiet' {
            $script:Notify.Icon = $script:IconQuiet
            $miStatus.Text = "Игра: $gTitle • Тихий игровой"
            $tip = "PC-Helper: ТИХИЙ ($gTitle) • ОЗУ: $($snap.FreeGb)/$($snap.TotalGb) ГБ"
            $miManualToggle.Text = 'Вернуть Тихий режим вручную'
        }
        'Light' {
            $script:Notify.Icon = $script:IconLight
            $miStatus.Text = "Игра: $gTitle • Лёгкий (бесшумный)"
            $tip = "PC-Helper: ЛЁГКИЙ ($gTitle) • ОЗУ: $($snap.FreeGb)/$($snap.TotalGb) ГБ"
            $miManualToggle.Text = 'Вернуть Тихий режим вручную'
        }
        default {
            $script:Notify.Icon = $script:IconIdle
            $miStatus.Text = 'Режим: Обычный (Тихий — ждём игру)'
            $tip = "PC-Helper: Тихий режим • ОЗУ: $($snap.FreeGb)/$($snap.TotalGb) ГБ"
            $miManualToggle.Text = 'Включить Полную мощь вручную'
        }
    }
    if ($tip.Length -gt 63) { $tip = $tip.Substring(0, 63) }
    $script:Notify.Text = $tip
}

$miDayMode.Add_Click({
    $script:Config.NightQuietMode = $false
    Save-GuardConfig -ConfigObj $script:Config
    $script:ConfigLastWrite = (Get-Item -LiteralPath $script:ConfigPath).LastWriteTimeUtc
    $g = Find-RunningConfiguredGame
    if ($g) { Apply-ActiveProfile -Profile $g.Profile -GameName $g.Name } elseif ($script:ManualOverride) { Apply-ActiveProfile -Profile 'Max' -GameName 'Вручную' }
    Update-TrayVisuals
})

$miNightMode.Add_Click({
    $script:Config.NightQuietMode = $true
    Save-GuardConfig -ConfigObj $script:Config
    $script:ConfigLastWrite = (Get-Item -LiteralPath $script:ConfigPath).LastWriteTimeUtc
    $g = Find-RunningConfiguredGame
    if ($g) { Apply-ActiveProfile -Profile $g.Profile -GameName $g.Name } elseif ($script:ManualOverride) { Apply-ActiveProfile -Profile 'Max' -GameName 'Вручную' }
    Update-TrayVisuals
})

$miPurgeNow.Add_Click({
    $res = Invoke-StandbyMemoryPurge
    if ($res.Success) { $script:SessionPurges++ }
    $script:Notify.ShowBalloonTip(2500, 'PC-Helper — Память', $res.Message, [System.Windows.Forms.ToolTipIcon]::Info)
    Update-TrayVisuals
})

$miCloseBrowsers.Add_Click({
    $closed = 0
    foreach ($b in @('browser', 'chrome', 'msedge', 'opera', 'firefox', 'brave')) {
        $procs = @(Get-Process -Name $b -ErrorAction SilentlyContinue)
        if ($procs.Count -gt 0) {
            $procs | Stop-Process -Force -ErrorAction SilentlyContinue
            $closed++
        }
    }
    Start-Sleep -Milliseconds 300
    [void](Invoke-StandbyMemoryPurge)
    $msg = if ($closed -gt 0) { "Закрыто браузеров: $closed и очищена резервная память!" } else { 'Открытых браузеров не найдено (резервная память очищена).' }
    $script:Notify.ShowBalloonTip(2500, 'PC-Helper — Освобождение ОЗУ', $msg, [System.Windows.Forms.ToolTipIcon]::Info)
    Update-TrayVisuals
})

$miManualToggle.Add_Click({
    if ($script:ActiveProfile -ne 'Idle') {
        $script:ManualOverride = $false
        Apply-ActiveProfile -Profile 'Idle'
    } else {
        $script:ManualOverride = $true
        Apply-ActiveProfile -Profile 'Max' -GameName 'Вручную'
    }
})

$openMainAction = {
    $mainPs = Join-Path $script:AppDir 'Main.ps1'
    if (Test-Path -LiteralPath $mainPs) {
        Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-STA', '-File', "`"$mainPs`"")
    }
}
$miOpenUi.Add_Click($openMainAction)
$script:Notify.Add_DoubleClick($openMainAction)

$miUpdate.Add_Click({
    $chk = Check-GitHubUpdate -AppDir $script:AppDir -RootDir $script:RootDir
    if (-not $chk.Ok) {
        $script:Notify.ShowBalloonTip(3500, 'PC-Helper — Обновление', $chk.Message, [System.Windows.Forms.ToolTipIcon]::Warning)
        return
    }
    if (-not $chk.HasUpdate) {
        $script:Notify.ShowBalloonTip(3000, 'PC-Helper — Обновление', $chk.Message, [System.Windows.Forms.ToolTipIcon]::Info)
        return
    }
    $script:Notify.ShowBalloonTip(3000, 'PC-Helper — Обновление', "Найдена v$($chk.RemoteVersion)! Скачиваю и обновляю...", [System.Windows.Forms.ToolTipIcon]::Info)
    $updaterCmd = ". '$($script:AppDir)\Updater.ps1'; Invoke-GitHubSelfUpdate -AppDir '$($script:AppDir)' -RootDir '$($script:RootDir)' | Out-Null"
    Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-Command', $updaterCmd)
})

$miExit.Add_Click({
    Apply-ActiveProfile -Profile 'Idle'
    $script:Timer.Stop()
    $script:Notify.Visible = $false
    $script:Notify.Dispose()
    [System.Windows.Forms.Application]::Exit()
})

# Главный лёгкий цикл раз в 4 секунды (0% CPU)
$script:TickCount = 0
$script:Timer = New-Object System.Windows.Forms.Timer
$script:Timer.Interval = 4000
$script:Timer.Add_Tick({
    $script:TickCount++
    Reload-ConfigIfChanged

    $detectedGame = Find-RunningConfiguredGame
    if ($null -ne $detectedGame) {
        Apply-ActiveProfile -Profile $detectedGame.Profile -GameName $detectedGame.Name
        # Авто-очистка ОЗУ: порог 2.5 ГБ для Max/Quiet и 1.8 ГБ для Light
        $thresholdMb = if ($script:ActiveProfile -eq 'Light') { 1800 } else { 2560 }
        $snap = Get-RamStatusSnapshot
        $secs = ((Get-Date) - $script:LastPurgeTime).TotalSeconds
        if ($snap.FreeMb -gt 0 -and $snap.FreeMb -lt $thresholdMb -and $secs -ge 60) {
            $r = Invoke-StandbyMemoryPurge
            $script:LastPurgeTime = Get-Date
            if ($r.Success) { $script:SessionPurges++ }
        }
    } elseif ($script:ManualOverride) {
        Apply-ActiveProfile -Profile 'Max' -GameName 'Вручную'
    } else {
        if ($script:ActiveProfile -ne 'Idle') {
            Apply-ActiveProfile -Profile 'Idle'
        }
        if (($script:TickCount % 150) -eq 10) {
            Invoke-WeeklyQuietCleanupIfDue
        }
    }

    if (($script:TickCount % 3) -eq 0) {
        Update-TrayVisuals
    }
    # Раз в ~5 минут чистим кэш завершённых PID
    if (($script:TickCount % 75) -eq 0 -and $script:AutoDetectCache.Count -gt 40) {
        $script:AutoDetectCache.Clear()
    }
})

# Первичное состояние при запуске
$initGame = Find-RunningConfiguredGame
if ($null -ne $initGame) {
    Apply-ActiveProfile -Profile $initGame.Profile -GameName $initGame.Name
} else {
    powercfg /setactive $script:BalancedGuid 2>$null | Out-Null
    powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMIN 5 2>$null | Out-Null
    powercfg /setactive SCHEME_CURRENT 2>$null | Out-Null
    Update-TrayVisuals
}

$script:Timer.Start()
[System.Windows.Forms.Application]::Run()
