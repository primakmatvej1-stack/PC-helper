#Requires -Version 5.1
# TrayGuard.ps1 — Тихий фоновый агент PC-Helper v7.0 в трее возле часов.
# Возможности v7.0:
#   • Индивидуальные профили мощности игр (Max / Quiet / Light / Off) + умный авто-детектор любых новых игр
#   • Режим «Кино / YouTube» (бесшумный кулер + экран не гаснет)
#   • Сторож папки «Загрузки» (Defender + скрипты/архивы + подпись + VirusTotal SHA-256)
#   • Ежедневный тихий авто-щит безопасности (4 флага) + контроль свободного места на SSD (<20 ГБ)
#   • Живой % CPU и свободная ОЗУ в подсказке возле часов + ежемесячный TRIM SSD + недельная авто-чистка (вкл. Discord)
#   • Таймер выключения ПК (30м / 1ч / 2ч / 3ч / Отмена) + тихая авто-проверка обновлений GitHub раз в день
#   • Полезные мелочи в 1 клик: перезапуск Проводника, сброс DNS, копирование сводки ПК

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

$script:AppDir          = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:RootDir         = Split-Path -Parent $script:AppDir
$script:ConfigPath      = Join-Path $script:RootDir 'guard_config.json'
$script:WeeklyPath      = Join-Path $script:RootDir 'last_weekly_clean.txt'
$script:UpdateCheckPath = Join-Path $script:RootDir 'last_update_check.txt'
$script:DiskWarnPath    = Join-Path $script:RootDir 'last_disk_warn.txt'
$script:RecycleWarnPath = Join-Path $script:RootDir 'last_recycle_warn.txt'

. (Join-Path $script:AppDir 'RamCleaner.ps1')
. (Join-Path $script:AppDir 'Updater.ps1')
. (Join-Path $script:AppDir 'GameProfiles.ps1')
. (Join-Path $script:AppDir 'DownloadGuard.ps1')
. (Join-Path $script:AppDir 'ComfortTweaks.ps1')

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
            Id        = 'DL2'
            Name      = 'Dying Light 2: Stay Human'
            Processes = @('DyingLightGame_x64_rwdi', 'DyingLightGame')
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
    $night     = $false
    $autoNight = $true
    $dlGuard   = $true
    $vtKey     = ''
    $games     = Get-DefaultGameProfiles
    if (Test-Path -LiteralPath $script:ConfigPath) {
        try {
            $obj = Get-Content -LiteralPath $script:ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($null -ne $obj) {
                if ($obj.PSObject.Properties.Name -contains 'NightQuietMode') {
                    $night = [bool]$obj.NightQuietMode
                }
                if ($obj.PSObject.Properties.Name -contains 'AutoNightSchedule') {
                    $autoNight = [bool]$obj.AutoNightSchedule
                }
                if ($obj.PSObject.Properties.Name -contains 'DownloadGuardEnabled') {
                    $dlGuard = [bool]$obj.DownloadGuardEnabled
                }
                if ($obj.PSObject.Properties.Name -contains 'VirusTotalApiKey' -and $obj.VirusTotalApiKey) {
                    $vtKey = [string]$obj.VirusTotalApiKey
                }
                if ($obj.PSObject.Properties.Name -contains 'Games' -and $obj.Games) {
                    $loaded = @($obj.Games)
                    if ($loaded.Count -gt 0) { $games = $loaded }
                }
            }
        } catch {}
    }
    return [PSCustomObject]@{
        NightQuietMode       = $night
        AutoNightSchedule    = $autoNight
        DownloadGuardEnabled = $dlGuard
        VirusTotalApiKey     = $vtKey
        Games                = $games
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

$script:BalancedGuid       = '381b4222-f694-41f0-9685-ff5bb260df2e'
$script:GamePowerGuid      = Get-GamePowerSchemeGuid
$script:Config             = Get-GuardConfig
$script:ConfigLastWrite    = if (Test-Path -LiteralPath $script:ConfigPath) { (Get-Item -LiteralPath $script:ConfigPath).LastWriteTimeUtc } else { [datetime]::MinValue }
$script:ActiveProfile      = 'Idle'   # Idle | Max | Quiet | Light | Cinema
$script:ActiveGameName     = ''
$script:ManualOverride     = $false
$script:CinemaMode         = $false
$script:ShutdownAt         = $null
$script:PausedServices     = New-Object System.Collections.ArrayList
$script:SessionPurges      = 0
$script:LastPurgeTime      = [datetime]::MinValue
$script:AutoDetectCache    = @{}
$script:LastDownloadResult  = $null
$script:LastBalloonAction   = ''
$script:CpuPercentCache     = 0
$script:LastBrowserHintTime = [datetime]::MinValue

function Test-IsAutoNightActiveNow {
    if (-not $script:Config.AutoNightSchedule) { return $false }
    $h = (Get-Date).Hour
    return ($h -ge 23 -or $h -lt 8)
}

function Get-BackgroundBrowsersRamInfo {
    $totalBytes = [int64]0
    $found = New-Object System.Collections.ArrayList
    foreach ($b in @('browser', 'chrome', 'msedge', 'opera', 'firefox', 'brave', 'vivaldi')) {
        $procs = @(Get-Process -Name $b -ErrorAction SilentlyContinue)
        if ($procs.Count -gt 0) {
            $sum = ($procs | Measure-Object -Property WorkingSet64 -Sum).Sum
            if ($null -ne $sum -and $sum -gt 0) {
                $totalBytes += [int64]$sum
                [void]$found.Add($b)
            }
        }
    }
    return [PSCustomObject]@{
        TotalMb = [math]::Round($totalBytes / 1MB, 0)
        TotalGb = [math]::Round($totalBytes / 1GB, 1)
        Names   = @($found)
    }
}

# Лёгкий счётчик загрузки CPU (0% нагрузки)
$script:CpuCounter = $null
try {
    $script:CpuCounter = New-Object System.Diagnostics.PerformanceCounter('Processor', '% Processor Time', '_Total')
    [void]$script:CpuCounter.NextValue()
} catch {
    $script:CpuCounter = $null
}

function Get-LiveCpuPercent {
    if ($null -ne $script:CpuCounter) {
        try {
            $val = [int][math]::Round($script:CpuCounter.NextValue())
            if ($val -lt 0) { $val = 0 }
            if ($val -gt 100) { $val = 100 }
            $script:CpuPercentCache = $val
            return $val
        } catch {}
    }
    return $script:CpuPercentCache
}

# Сторож папки «Загрузки»
$script:DownloadWatcher = New-Object PCHelper.DownloadWatcher
function Sync-DownloadWatcherState {
    if ($script:Config.DownloadGuardEnabled) {
        if (-not $script:DownloadWatcher.IsRunning) {
            $dlPath = Get-UserDownloadsFolderPath
            if ($dlPath) { [void]$script:DownloadWatcher.Start($dlPath) }
        }
    } else {
        if ($script:DownloadWatcher.IsRunning) {
            $script:DownloadWatcher.Stop()
        }
    }
}

function Reload-ConfigIfChanged {
    if (Test-Path -LiteralPath $script:ConfigPath) {
        $lw = (Get-Item -LiteralPath $script:ConfigPath).LastWriteTimeUtc
        if ($lw -ne $script:ConfigLastWrite) {
            $script:ConfigLastWrite = $lw
            $script:Config = Get-GuardConfig
            Sync-DownloadWatcherState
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
        [ValidateSet('Idle', 'Max', 'Quiet', 'Light', 'Cinema')]
        [string]$Profile,
        [string]$GameName = ''
    )

    $effective = $Profile
    $nightNow  = ($script:Config.NightQuietMode -or (Test-IsAutoNightActiveNow))
    if ($nightNow -and $effective -eq 'Max') {
        $effective = 'Quiet'
    }

    if ($effective -eq $script:ActiveProfile -and $GameName -eq $script:ActiveGameName) {
        return
    }

    $wasIdle = ($script:ActiveProfile -in @('Idle', 'Cinema'))
    $script:ActiveProfile  = $effective
    $script:ActiveGameName = $GameName

    # Умный совет про «забытый браузер» при входе в тяжёлую игру (ничего не закрывает сам!)
    if ($wasIdle -and $Profile -eq 'Max' -and $GameName -ne 'Вручную') {
        if (((Get-Date) - $script:LastBrowserHintTime).TotalMinutes -ge 30) {
            $br = Get-BackgroundBrowsersRamInfo
            if ($br.TotalMb -ge 1200) {
                $script:LastBrowserHintTime = Get-Date
                $script:LastBalloonAction   = 'CLOSE_BROWSERS'
                $script:Notify.ShowBalloonTip(5500, "Браузер ест $($br.TotalGb) ГБ ОЗУ в фоне!", "Ты запустил $GameName. Кликни по этому уведомлению, чтобы закрыть браузер и освободить память для игры!", [System.Windows.Forms.ToolTipIcon]::Info)
            }
        }
    }

    switch ($effective) {
        'Max' {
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
        'Cinema' {
            # Режим Кино / YouTube: бесшумный кулер CPU (макс 85%) + монитор и сон НЕ гаснут!
            try { [void][PCHelper.TimerRes]::SetGamingTimer($false) } catch {}
            powercfg /setactive $script:BalancedGuid 2>$null | Out-Null
            powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMIN 5 2>$null | Out-Null
            powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 85 2>$null | Out-Null
            powercfg /change monitor-timeout-ac 0 2>$null | Out-Null
            powercfg /change standby-timeout-ac 0 2>$null | Out-Null
            powercfg /setactive SCHEME_CURRENT 2>$null | Out-Null
            Resume-BackgroundWinServices
        }
        'Idle' {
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
    if ($script:ActiveProfile -notin @('Idle', 'Cinema')) { return }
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

        $folders = New-Object System.Collections.ArrayList
        foreach ($f in @($env:TEMP, "$env:ProgramData\Microsoft\Windows\WER\ReportArchive", "$env:LOCALAPPDATA\CrashDumps")) {
            if ($f) { [void]$folders.Add($f) }
        }
        # Кэш Discord чистим ТОЛЬКО если Discord сейчас закрыт (чтобы не трогать активный звонок!)
        $discordRunning = @(Get-Process -Name 'Discord' -ErrorAction SilentlyContinue).Count -gt 0
        if (-not $discordRunning) {
            foreach ($df in @("$env:APPDATA\discord\Cache", "$env:APPDATA\discord\Code Cache", "$env:APPDATA\discord\GPUCache")) {
                if ($df) { [void]$folders.Add($df) }
            }
        }

        foreach ($folder in $folders) {
            if ([string]::IsNullOrWhiteSpace($folder) -or -not (Test-Path -LiteralPath $folder)) { continue }
            Get-ChildItem -LiteralPath $folder -File -Recurse -Force -ErrorAction SilentlyContinue |
                Where-Object { ((Get-Date) - $_.LastWriteTime).TotalHours -gt 24 } |
                ForEach-Object { try { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue } catch {} }
        }
        [System.IO.File]::WriteAllText($script:WeeklyPath, (Get-Date).ToString('o'), [System.Text.UTF8Encoding]::new($false))
    } catch {}
}

function Invoke-DailyUpdateCheckIfDue {
    if ($script:ActiveProfile -notin @('Idle', 'Cinema')) { return }
    try {
        if (Test-Path -LiteralPath $script:UpdateCheckPath) {
            $raw = (Get-Content -LiteralPath $script:UpdateCheckPath -Raw -ErrorAction SilentlyContinue).Trim()
            $dt  = [datetime]::MinValue
            if ([datetime]::TryParse($raw, [ref]$dt) -and (((Get-Date) - $dt).TotalHours -lt 24)) { return }
        }
        [System.IO.File]::WriteAllText($script:UpdateCheckPath, (Get-Date).ToString('o'), [System.Text.UTF8Encoding]::new($false))
        $chk = Check-GitHubUpdate -AppDir $script:AppDir -RootDir $script:RootDir
        if ($chk.Ok -and $chk.HasUpdate) {
            $script:LastBalloonAction = 'UPDATE'
            $script:Notify.ShowBalloonTip(5000, "PC-Helper — Доступна v$($chk.RemoteVersion)!", "Вышло обновление! Кликни по этому уведомлению, чтобы обновиться в 1 клик.", [System.Windows.Forms.ToolTipIcon]::Info)
        }
    } catch {}
}

function Invoke-DailyDiskSpaceCheckIfDue {
    if ($script:ActiveProfile -notin @('Idle', 'Cinema')) { return }
    try {
        if (Test-Path -LiteralPath $script:DiskWarnPath) {
            $raw = (Get-Content -LiteralPath $script:DiskWarnPath -Raw -ErrorAction SilentlyContinue).Trim()
            $dt  = [datetime]::MinValue
            if ([datetime]::TryParse($raw, [ref]$dt) -and (((Get-Date) - $dt).TotalHours -lt 24)) { return }
        }
        [System.IO.File]::WriteAllText($script:DiskWarnPath, (Get-Date).ToString('o'), [System.Text.UTF8Encoding]::new($false))
        $warns = @(Get-LowDiskSpaceWarnings -MinFreeGb 20)
        if ($warns.Count -gt 0) {
            $script:LastBalloonAction = 'OPEN_UI'
            $script:Notify.ShowBalloonTip(4500, 'PC-Helper — Мало места на SSD!', "На диске мало места: $($warns -join ', '). Освободи 20+ ГБ, чтобы SSD и игры не тормозили.", [System.Windows.Forms.ToolTipIcon]::Warning)
        }
    } catch {}
}

function Invoke-WeeklyRecycleCheckIfDue {
    if ($script:ActiveProfile -notin @('Idle', 'Cinema')) { return }
    try {
        if (Test-Path -LiteralPath $script:RecycleWarnPath) {
            $raw = (Get-Content -LiteralPath $script:RecycleWarnPath -Raw -ErrorAction SilentlyContinue).Trim()
            $dt  = [datetime]::MinValue
            if ([datetime]::TryParse($raw, [ref]$dt) -and (((Get-Date) - $dt).TotalDays -lt 7)) { return }
        }
        [System.IO.File]::WriteAllText($script:RecycleWarnPath, (Get-Date).ToString('o'), [System.Text.UTF8Encoding]::new($false))
        $binGb = Get-RecycleBinSizeGb
        if ($binGb -ge 3.0) {
            $script:LastBalloonAction = 'OPEN_RECYCLE'
            $script:Notify.ShowBalloonTip(5000, "В Корзине накопилось $binGb ГБ!", 'Кликни сюда, чтобы открыть Корзину и при желании очистить место на SSD.', [System.Windows.Forms.ToolTipIcon]::Info)
        }
    } catch {}
}

function Process-DownloadWatcherQueue {
    if (-not $script:Config.DownloadGuardEnabled -or -not $script:DownloadWatcher.IsRunning) { return }
    $ready = $script:DownloadWatcher.DequeueReady()
    if (-not $ready -or $ready.Length -eq 0) { return }

    foreach ($item in $ready) {
        if (-not (Test-Path -LiteralPath $item.Path -PathType Leaf)) { continue }
        if (Test-FileIsLockedForRead -FilePath $item.Path) {
            $script:DownloadWatcher.Requeue($item, 3.0)
            continue
        }

        $res = Invoke-DownloadFileInspect -FilePath $item.Path -VirusTotalApiKey $script:Config.VirusTotalApiKey
        if ($res.Skipped) { continue }

        Save-DownloadGuardLogEntry -RootDir $script:RootDir -InspectResult $res
        $script:LastDownloadResult = $res
        $miCheckLastVt.Enabled = ([bool]$res.VtUrl)
        $miCheckLastVt.Text    = "VirusTotal: $($res.FileName)"

        if ($res.Severity -eq 'THREAT') {
            $script:LastBalloonAction = 'VT'
            $script:Notify.ShowBalloonTip(7000, $res.Title, $res.Summary, [System.Windows.Forms.ToolTipIcon]::Error)
        } elseif ($res.Severity -eq 'WARN') {
            $script:LastBalloonAction = 'VT'
            $script:Notify.ShowBalloonTip(5500, $res.Title, $res.Summary, [System.Windows.Forms.ToolTipIcon]::Warning)
        }
    }
}

# --- Иконки и меню в трее ---
$script:IconIdle   = New-TrayCircleIcon -HexColor '#475569'  # Серо-синий: Тихий обычный
$script:IconMax    = New-TrayCircleIcon -HexColor '#10B981'  # Ярко-зелёный: Полная мощь (Majestic)
$script:IconQuiet  = New-TrayCircleIcon -HexColor '#06B6D4'  # Бирюзовый: Средний тихий (DBD / Ночь)
$script:IconLight  = New-TrayCircleIcon -HexColor '#3B82F6'  # Синий: Лёгкий бесшумный (Roblox)
$script:IconCinema = New-TrayCircleIcon -HexColor '#8B5CF6'  # Фиолетовый: Режим Кино / YouTube

$script:Notify = New-Object System.Windows.Forms.NotifyIcon
$script:Notify.Icon    = $script:IconIdle
$script:Notify.Visible = $true

$menu = New-Object System.Windows.Forms.ContextMenuStrip

$miStatus        = New-Object System.Windows.Forms.ToolStripMenuItem('Режим: Обычный (Тихий)')
$miStatus.Enabled = $false
$miDayMode       = New-Object System.Windows.Forms.ToolStripMenuItem('Дневной режим (по профилям игр)')
$miNightMode     = New-Object System.Windows.Forms.ToolStripMenuItem('Ночной режим (тише кулер CPU везде)')
$miAutoNight     = New-Object System.Windows.Forms.ToolStripMenuItem('Авто-ночной тихий режим (23:00–08:00)')
$miCinemaMode    = New-Object System.Windows.Forms.ToolStripMenuItem('Режим «Кино / YouTube» (тихо + не гасить экран)')

$miDownloadGuard = New-Object System.Windows.Forms.ToolStripMenuItem('Сторож папки «Загрузки» (от вирусов)')
$miCheckLastVt   = New-Object System.Windows.Forms.ToolStripMenuItem('Проверить последний файл на VirusTotal')
$miCheckLastVt.Enabled = $false

$miPurgeNow      = New-Object System.Windows.Forms.ToolStripMenuItem('Очистить резервную ОЗУ сейчас')
$miCloseBrowsers = New-Object System.Windows.Forms.ToolStripMenuItem('Закрыть браузеры (освободить ОЗУ перед игрой)')
$miManualToggle  = New-Object System.Windows.Forms.ToolStripMenuItem('Включить Полную мощь вручную')

# Подменю: Таймер выключения ПК
$miShutdownMenu   = New-Object System.Windows.Forms.ToolStripMenuItem('Таймер выключения ПК')
$miSd30           = New-Object System.Windows.Forms.ToolStripMenuItem('Выключить через 30 минут')
$miSd60           = New-Object System.Windows.Forms.ToolStripMenuItem('Выключить через 1 час')
$miSd120          = New-Object System.Windows.Forms.ToolStripMenuItem('Выключить через 2 часа')
$miSd180          = New-Object System.Windows.Forms.ToolStripMenuItem('Выключить через 3 часа')
$miSdCancel       = New-Object System.Windows.Forms.ToolStripMenuItem('Отменить таймер выключения')
[void]$miShutdownMenu.DropDownItems.AddRange(@($miSd30, $miSd60, $miSd120, $miSd180, (New-Object System.Windows.Forms.ToolStripSeparator), $miSdCancel))

# Подменю: Полезные мелочи (1 клик)
$miToolsMenu      = New-Object System.Windows.Forms.ToolStripMenuItem('Полезные мелочи (1 клик)')
$miWhoLoadsPc     = New-Object System.Windows.Forms.ToolStripMenuItem('Кто сейчас грузит ПК? (Топ ОЗУ и CPU)')
$miShieldNow      = New-Object System.Windows.Forms.ToolStripMenuItem('Проверить щит безопасности (4 флага) сейчас')
$miRestartExpl    = New-Object System.Windows.Forms.ToolStripMenuItem('Перезапустить Проводник (если зависла панель)')
$miFlushDns       = New-Object System.Windows.Forms.ToolStripMenuItem('Сбросить кэш сети / DNS (если тупит интернет)')
$miCopySpecs      = New-Object System.Windows.Forms.ToolStripMenuItem('Скопировать краткую сводку ПК в буфер')
$miOpenDownloads  = New-Object System.Windows.Forms.ToolStripMenuItem('Открыть папку «Загрузки»')
[void]$miToolsMenu.DropDownItems.AddRange(@($miWhoLoadsPc, $miShieldNow, $miRestartExpl, $miFlushDns, $miCopySpecs, $miOpenDownloads))

$miOpenUi        = New-Object System.Windows.Forms.ToolStripMenuItem('Открыть окно PC-Helper v7.3')
$miUpdate        = New-Object System.Windows.Forms.ToolStripMenuItem('Проверить обновления с GitHub')
$miExit          = New-Object System.Windows.Forms.ToolStripMenuItem('Выйти из трея (до перезагрузки)')

[void]$menu.Items.Add($miStatus)
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$menu.Items.Add($miDayMode)
[void]$menu.Items.Add($miNightMode)
[void]$menu.Items.Add($miAutoNight)
[void]$menu.Items.Add($miCinemaMode)
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$menu.Items.Add($miDownloadGuard)
[void]$menu.Items.Add($miCheckLastVt)
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$menu.Items.Add($miPurgeNow)
[void]$menu.Items.Add($miCloseBrowsers)
[void]$menu.Items.Add($miManualToggle)
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$menu.Items.Add($miShutdownMenu)
[void]$menu.Items.Add($miToolsMenu)
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$menu.Items.Add($miOpenUi)
[void]$menu.Items.Add($miUpdate)
[void]$menu.Items.Add($miExit)

$script:Notify.ContextMenuStrip = $menu

function Update-TrayVisuals {
    $snap   = Get-RamStatusSnapshot
    $cpuPct = Get-LiveCpuPercent

    $miDayMode.Checked       = (-not $script:Config.NightQuietMode)
    $miNightMode.Checked     = $script:Config.NightQuietMode
    $miAutoNight.Checked     = $script:Config.AutoNightSchedule
    $miCinemaMode.Checked    = $script:CinemaMode
    $miDownloadGuard.Checked = $script:Config.DownloadGuardEnabled

    if ($null -ne $script:ShutdownAt) {
        if ((Get-Date) -ge $script:ShutdownAt) {
            $script:ShutdownAt = $null
            $miShutdownMenu.Text = 'Таймер выключения ПК'
        } else {
            $miShutdownMenu.Text = "Таймер выключения (в $($script:ShutdownAt.ToString('HH:mm')))"
        }
    } else {
        $miShutdownMenu.Text = 'Таймер выключения ПК'
    }

    $gTitle = if ($script:ActiveGameName) { $script:ActiveGameName } else { 'Вручную' }
    $ramStr = "$($snap.FreeGb)/$($snap.TotalGb)ГБ"
    switch ($script:ActiveProfile) {
        'Max' {
            $script:Notify.Icon  = $script:IconMax
            $miStatus.Text       = "Игра: $gTitle • Полная мощь • CPU $cpuPct%"
            $tip                 = "PC-Helper: МАКС • CPU $cpuPct% • ОЗУ $ramStr"
            $miManualToggle.Text = 'Вернуть Тихий режим вручную'
        }
        'Quiet' {
            $script:Notify.Icon  = $script:IconQuiet
            $miStatus.Text       = "Игра: $gTitle • Тихий игровой • CPU $cpuPct%"
            $tip                 = "PC-Helper: ТИХИЙ • CPU $cpuPct% • ОЗУ $ramStr"
            $miManualToggle.Text = 'Вернуть Тихий режим вручную'
        }
        'Light' {
            $script:Notify.Icon  = $script:IconLight
            $miStatus.Text       = "Игра: $gTitle • Лёгкий • CPU $cpuPct%"
            $tip                 = "PC-Helper: ЛЁГКИЙ • CPU $cpuPct% • ОЗУ $ramStr"
            $miManualToggle.Text = 'Вернуть Тихий режим вручную'
        }
        'Cinema' {
            $script:Notify.Icon  = $script:IconCinema
            $miStatus.Text       = "Кино/YouTube (тихо, экран не гаснет) • CPU $cpuPct%"
            $tip                 = "PC-Helper: Кино • CPU $cpuPct% • ОЗУ $ramStr"
            $miManualToggle.Text = 'Включить Полную мощь вручную'
        }
        default {
            $script:Notify.Icon  = $script:IconIdle
            $miStatus.Text       = "Обычный Тихий • CPU $cpuPct% • ОЗУ $ramStr"
            $tip                 = "PC-Helper: Тихий • CPU $cpuPct% • ОЗУ $ramStr"
            $miManualToggle.Text = 'Включить Полную мощь вручную'
        }
    }
    if ($tip.Length -gt 63) { $tip = $tip.Substring(0, 63) }
    $script:Notify.Text = $tip
}

function Set-ShutdownTimerMinutes {
    param([int]$Minutes)
    shutdown.exe /a 2>$null | Out-Null
    if ($Minutes -le 0) {
        $script:ShutdownAt = $null
        $script:LastBalloonAction = ''
        $script:Notify.ShowBalloonTip(2500, 'PC-Helper — Таймер отменён', 'Автовыключение ПК отменено.', [System.Windows.Forms.ToolTipIcon]::Info)
    } else {
        $sec = $Minutes * 60
        shutdown.exe /s /t $sec /c "PC-Helper: компьютер выключится через $Minutes мин." 2>$null | Out-Null
        $script:ShutdownAt = (Get-Date).AddMinutes($Minutes)
        $script:LastBalloonAction = ''
        $script:Notify.ShowBalloonTip(3500, 'PC-Helper — Таймер выключения', "ПК выключится сам в $($script:ShutdownAt.ToString('HH:mm')) (через $Minutes мин). Отменить можно в трее.", [System.Windows.Forms.ToolTipIcon]::Info)
    }
    Update-TrayVisuals
}

$miSd30.Add_Click({ Set-ShutdownTimerMinutes 30 })
$miSd60.Add_Click({ Set-ShutdownTimerMinutes 60 })
$miSd120.Add_Click({ Set-ShutdownTimerMinutes 120 })
$miSd180.Add_Click({ Set-ShutdownTimerMinutes 180 })
$miSdCancel.Add_Click({ Set-ShutdownTimerMinutes 0 })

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

$miAutoNight.Add_Click({
    $script:Config.AutoNightSchedule = (-not $script:Config.AutoNightSchedule)
    Save-GuardConfig -ConfigObj $script:Config
    $script:ConfigLastWrite = (Get-Item -LiteralPath $script:ConfigPath).LastWriteTimeUtc
    $g = Find-RunningConfiguredGame
    if ($g) { Apply-ActiveProfile -Profile $g.Profile -GameName $g.Name } elseif ($script:ManualOverride) { Apply-ActiveProfile -Profile 'Max' -GameName 'Вручную' }
    $stTxt = if ($script:Config.AutoNightSchedule) { 'Авто-ночной тихий режим ВКЛЮЧЁН: с 23:00 до 08:00 кулер сам станет тише!' } else { 'Авто-ночной режим по расписанию выключен.' }
    $script:LastBalloonAction = ''
    $script:Notify.ShowBalloonTip(2500, 'PC-Helper — Ночное расписание', $stTxt, [System.Windows.Forms.ToolTipIcon]::Info)
    Update-TrayVisuals
})

$miCinemaMode.Add_Click({
    $script:CinemaMode = (-not $script:CinemaMode)
    if ($script:CinemaMode) {
        $script:ManualOverride = $false
        Apply-ActiveProfile -Profile 'Cinema' -GameName 'Кино / YouTube'
        $script:LastBalloonAction = ''
        $script:Notify.ShowBalloonTip(2500, 'PC-Helper — Режим Кино', 'Кулер CPU приглушён, экран не погаснет! При запуске игры сам включится игровой режим.', [System.Windows.Forms.ToolTipIcon]::Info)
    } else {
        Apply-ActiveProfile -Profile 'Idle'
    }
    Update-TrayVisuals
})

$miDownloadGuard.Add_Click({
    $script:Config.DownloadGuardEnabled = (-not $script:Config.DownloadGuardEnabled)
    Save-GuardConfig -ConfigObj $script:Config
    $script:ConfigLastWrite = (Get-Item -LiteralPath $script:ConfigPath).LastWriteTimeUtc
    Sync-DownloadWatcherState
    $stTxt = if ($script:Config.DownloadGuardEnabled) { 'Сторож папки «Загрузки» ВКЛЮЧЁН — проверяю новые скачанные файлы.' } else { 'Сторож папки «Загрузки» выключен.' }
    $script:LastBalloonAction = ''
    $script:Notify.ShowBalloonTip(2500, 'PC-Helper — Сторож Загрузок', $stTxt, [System.Windows.Forms.ToolTipIcon]::Info)
    Update-TrayVisuals
})

$miCheckLastVt.Add_Click({
    if ($script:LastDownloadResult -and $script:LastDownloadResult.VtUrl) {
        Start-Process $script:LastDownloadResult.VtUrl
    }
})

$miPurgeNow.Add_Click({
    $res = Invoke-StandbyMemoryPurge
    if ($res.Success) { $script:SessionPurges++ }
    $script:LastBalloonAction = ''
    $script:Notify.ShowBalloonTip(2500, 'PC-Helper — Память', $res.Message, [System.Windows.Forms.ToolTipIcon]::Info)
    Update-TrayVisuals
})

$closeBrowsersAction = {
    $closed = 0
    foreach ($b in @('browser', 'chrome', 'msedge', 'opera', 'firefox', 'brave', 'vivaldi')) {
        $procs = @(Get-Process -Name $b -ErrorAction SilentlyContinue)
        if ($procs.Count -gt 0) {
            $procs | Stop-Process -Force -ErrorAction SilentlyContinue
            $closed++
        }
    }
    Start-Sleep -Milliseconds 300
    [void](Invoke-StandbyMemoryPurge)
    $msg = if ($closed -gt 0) { "Закрыто браузеров: $closed и очищена резервная память!" } else { 'Открытых браузеров не найдено (резервная память очищена).' }
    $script:LastBalloonAction = ''
    $script:Notify.ShowBalloonTip(2500, 'PC-Helper — Освобождение ОЗУ', $msg, [System.Windows.Forms.ToolTipIcon]::Info)
    Update-TrayVisuals
}
$miCloseBrowsers.Add_Click($closeBrowsersAction)

$miManualToggle.Add_Click({
    if ($script:ActiveProfile -in @('Max', 'Quiet', 'Light')) {
        $script:ManualOverride = $false
        Apply-ActiveProfile -Profile 'Idle'
    } else {
        $script:CinemaMode     = $false
        $script:ManualOverride = $true
        Apply-ActiveProfile -Profile 'Max' -GameName 'Вручную'
    }
})

$miWhoLoadsPc.Add_Click({
    $summary = Get-TopResourceProcessesText
    $script:LastBalloonAction = ''
    $script:Notify.ShowBalloonTip(6000, 'PC-Helper — Кто сейчас грузит ПК', $summary, [System.Windows.Forms.ToolTipIcon]::Info)
})

$miShieldNow.Add_Click({
    $res = Invoke-DailySecurityShieldCheck -RootDir $script:RootDir -Force
    $icon = if ($res.HasAlert) { [System.Windows.Forms.ToolTipIcon]::Error } else { [System.Windows.Forms.ToolTipIcon]::Info }
    $script:LastBalloonAction = if ($res.HasAlert) { 'OPEN_UI' } else { '' }
    $script:Notify.ShowBalloonTip(4500, 'PC-Helper — Щит безопасности', $res.Summary, $icon)
})

$miRestartExpl.Add_Click({
    try {
        Stop-Process -Name 'explorer' -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 600
        if (@(Get-Process -Name 'explorer' -ErrorAction SilentlyContinue).Count -eq 0) {
            Start-Process 'explorer.exe'
        }
        $script:LastBalloonAction = ''
        $script:Notify.ShowBalloonTip(2500, 'PC-Helper', 'Проводник Windows и панель задач перезапущены!', [System.Windows.Forms.ToolTipIcon]::Info)
    } catch {}
})

$miFlushDns.Add_Click({
    ipconfig /flushdns 2>$null | Out-Null
    $script:LastBalloonAction = ''
    $script:Notify.ShowBalloonTip(2500, 'PC-Helper — Сеть', 'Кэш DNS очищен! Если сайты или Discord тормозили — должно стать бодрее.', [System.Windows.Forms.ToolTipIcon]::Info)
})

$miCopySpecs.Add_Click({
    try {
        $cpu  = (Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1).Name
        $gpu  = (Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch 'Microsoft Basic' } | Select-Object -First 1).Name
        $snap = Get-RamStatusSnapshot
        $disks = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue |
            ForEach-Object { "$($_.DeviceID) $([math]::Round($_.FreeSpace/1GB,0))/$([math]::Round($_.Size/1GB,0))ГБ" }) -join ', '
        $ver  = Get-LocalAppVersion -RootDir $script:RootDir
        $txt  = "PC-Helper v$ver | Режим: $($script:ActiveProfile) | CPU: $cpu ($($script:CpuPercentCache)%) | GPU: $gpu | ОЗУ свободно: $($snap.FreeGb)/$($snap.TotalGb) ГБ | Диски: $disks"
        [System.Windows.Forms.Clipboard]::SetText($txt)
        $script:LastBalloonAction = ''
        $script:Notify.ShowBalloonTip(2500, 'PC-Helper — Сводка скопирована', 'Краткая сводка ПК скопирована в буфер — просто нажми Ctrl+V в чате!', [System.Windows.Forms.ToolTipIcon]::Info)
    } catch {}
})

$miOpenDownloads.Add_Click({
    $dlPath = Get-UserDownloadsFolderPath
    if ($dlPath) { Start-Process 'explorer.exe' -ArgumentList "`"$dlPath`"" }
})

$openMainAction = {
    $mainPs = Join-Path $script:AppDir 'Main.ps1'
    if (Test-Path -LiteralPath $mainPs) {
        Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-STA', '-File', "`"$mainPs`"")
    }
}
$miOpenUi.Add_Click($openMainAction)
$script:Notify.Add_DoubleClick($openMainAction)

$startSelfUpdateAction = {
    $updaterCmd = ". '$($script:AppDir)\Updater.ps1'; Invoke-GitHubSelfUpdate -AppDir '$($script:AppDir)' -RootDir '$($script:RootDir)' | Out-Null"
    Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-Command', $updaterCmd)
}

$miUpdate.Add_Click({
    $chk = Check-GitHubUpdate -AppDir $script:AppDir -RootDir $script:RootDir
    if (-not $chk.Ok) {
        $script:LastBalloonAction = ''
        $script:Notify.ShowBalloonTip(3500, 'PC-Helper — Обновление', $chk.Message, [System.Windows.Forms.ToolTipIcon]::Warning)
        return
    }
    if (-not $chk.HasUpdate) {
        $script:LastBalloonAction = ''
        $script:Notify.ShowBalloonTip(3000, 'PC-Helper — Обновление', $chk.Message, [System.Windows.Forms.ToolTipIcon]::Info)
        return
    }
    $script:LastBalloonAction = ''
    $script:Notify.ShowBalloonTip(3000, 'PC-Helper — Обновление', "Найдена v$($chk.RemoteVersion)! Скачиваю и обновляю...", [System.Windows.Forms.ToolTipIcon]::Info)
    & $startSelfUpdateAction
})

$script:Notify.Add_BalloonTipClicked({
    switch ($script:LastBalloonAction) {
        'VT' {
            if ($script:LastDownloadResult -and $script:LastDownloadResult.VtUrl) {
                Start-Process $script:LastDownloadResult.VtUrl
            }
        }
        'UPDATE' {
            $script:Notify.ShowBalloonTip(2500, 'PC-Helper — Обновление', 'Скачиваю и устанавливаю обновление...', [System.Windows.Forms.ToolTipIcon]::Info)
            & $startSelfUpdateAction
        }
        'OPEN_UI' {
            & $openMainAction
        }
        'CLOSE_BROWSERS' {
            & $closeBrowsersAction
        }
        'OPEN_RECYCLE' {
            Start-Process 'explorer.exe' -ArgumentList 'shell:RecycleBinFolder'
        }
    }
})

$miExit.Add_Click({
    Apply-ActiveProfile -Profile 'Idle'
    $script:Timer.Stop()
    try { $script:DownloadWatcher.Dispose() } catch {}
    try { if ($script:CpuCounter) { $script:CpuCounter.Dispose() } } catch {}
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

    # 1. Проверяем очередь сторожа папки «Загрузки»
    Process-DownloadWatcherQueue

    # 2. Авто-переключение профилей игр
    $detectedGame = Find-RunningConfiguredGame
    if ($null -ne $detectedGame) {
        $script:CinemaMode = $false
        Apply-ActiveProfile -Profile $detectedGame.Profile -GameName $detectedGame.Name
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
    } elseif ($script:CinemaMode) {
        Apply-ActiveProfile -Profile 'Cinema' -GameName 'Кино / YouTube'
    } else {
        if ($script:ActiveProfile -ne 'Idle') {
            Apply-ActiveProfile -Profile 'Idle'
        }
    }

    # 3. Тихие фоновые задачи — СТРОГО когда НЕ в игре (Idle / Cinema), разнесённые по тикам!
    if ($script:ActiveProfile -in @('Idle', 'Cinema')) {
        if (($script:TickCount % 900) -eq 25) {
            # Раз в час проверяем, не пора ли прогнать суточный авто-щит безопасности (4 флага)
            $shield = Invoke-DailySecurityShieldCheck -RootDir $script:RootDir
            if ($shield.Ran -and $shield.HasAlert) {
                $script:LastBalloonAction = 'OPEN_UI'
                $script:Notify.ShowBalloonTip(7000, 'ТРЕВОГА — Авто-щит PC-Helper!', $shield.Summary, [System.Windows.Forms.ToolTipIcon]::Error)
            }
        }
        if (($script:TickCount % 900) -eq 35) {
            Invoke-DailyDiskSpaceCheckIfDue
        }
        if (($script:TickCount % 900) -eq 45) {
            Invoke-DailyUpdateCheckIfDue
        }
        if (($script:TickCount % 900) -eq 90) {
            [void](Invoke-MonthlySsdTrimIfDue -RootDir $script:RootDir)
        }
        if (($script:TickCount % 900) -eq 120) {
            Invoke-WeeklyRecycleCheckIfDue
        }
        if (($script:TickCount % 150) -eq 10) {
            Invoke-WeeklyQuietCleanupIfDue
        }
    }

    if (($script:TickCount % 3) -eq 0) {
        Update-TrayVisuals
    }
    if (($script:TickCount % 75) -eq 0 -and $script:AutoDetectCache.Count -gt 40) {
        $script:AutoDetectCache.Clear()
    }
})

# Первичное состояние при запуске
Sync-DownloadWatcherState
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
