#Requires -Version 5.1
# TrayGuard.ps1 — Тихий фоновый агент PC-Helper v6 в трее возле часов.
# Автоматически включает Игровой режим при запуске GTA V / Majestic RP
# и возвращает Тихий обычный режим при выходе из игры.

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

# Встроенный игровой таймер Windows (NtSetTimerResolution — как в ISLC, строго во время игры!)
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
            // 10000 * 100ns = 1.0 ms (ровный frametime без лишней нагрузки на Xeon)
            int res = NtSetTimerResolution(10000, enable, out current);
            return res == 0;
        }
    }
}
'@
}

# Загрузка / сохранение настроек агента (Дневной или Ночной тихий профиль)
function Get-GuardConfig {
    $def = [PSCustomObject]@{ NightQuietMode = $false }
    if (Test-Path -LiteralPath $script:ConfigPath) {
        try {
            $obj = Get-Content -LiteralPath $script:ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($null -ne $obj -and ($obj.PSObject.Properties.Name -contains 'NightQuietMode')) {
                return [PSCustomObject]@{ NightQuietMode = [bool]$obj.NightQuietMode }
            }
        } catch {}
    }
    return $def
}

function Save-GuardConfig {
    param([bool]$NightQuietMode)
    try {
        $json = (@{ NightQuietMode = $NightQuietMode } | ConvertTo-Json)
        [System.IO.File]::WriteAllText($script:ConfigPath, $json, [System.Text.UTF8Encoding]::new($false))
    } catch {}
}

# Создание аккуратной цветной иконки для трея в памяти (без внешних .ico файлов)
function New-TrayCircleIcon {
    param([string]$HexColor)
    $bmp = New-Object System.Drawing.Bitmap(32, 32)
    $g   = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::Transparent)

    $bgColor = [System.Drawing.ColorTranslator]::FromHtml($HexColor)
    $bgBrush = New-Object System.Drawing.SolidBrush($bgColor)
    $borderPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(220, 15, 23, 42), 2.5)
    $g.FillEllipse($bgBrush, 3, 3, 26, 26)
    $g.DrawEllipse($borderPen, 3, 3, 26, 26)

    # Маленький белый значок молнии/щита в центре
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

# Получение или создание игровой схемы питания (Ultimate или High Performance)
function Get-GamePowerSchemeGuid {
    $ultGuid = 'e9a42b02-d5df-448d-aa00-03f14749eb61'
    $hpGuid  = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
    $schemes = (powercfg /list 2>$null) -join "`n"
    if ($schemes -match '([0-9a-fA-F-]{36})\s+\((Максимальная|Ultimate)') {
        return $Matches[1]
    }
    $dup = (powercfg /duplicatescheme $ultGuid 2>$null) -join ' '
    if ($dup -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') {
        return $Matches[1]
    }
    if ($schemes -notmatch $hpGuid) { powercfg /duplicatescheme $hpGuid 2>$null | Out-Null }
    return $hpGuid
}

$script:BalancedGuid     = '381b4222-f694-41f0-9685-ff5bb260df2e'
$script:GamePowerGuid    = Get-GamePowerSchemeGuid
$script:Config           = Get-GuardConfig
$script:IsGameModeActive = $false
$script:ManualOverride   = $false
$script:PausedServices   = New-Object System.Collections.ArrayList
$script:SessionPurges    = 0
$script:LastPurgeTime    = [datetime]::MinValue

function Enter-GameMode {
    if ($script:IsGameModeActive) { return }
    $script:IsGameModeActive = $true

    # 1. Схема питания (Дневная полная мощь или Ночной тихий режим без скачков турбобуста)
    powercfg /setactive $script:GamePowerGuid 2>$null | Out-Null
    powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR CPMINCORES 100 2>$null | Out-Null
    if ($script:Config.NightQuietMode) {
        # Ночной тихий режим: 99% убирает резкий вой кулера Xeon от скачков Turbo Boost
        powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMIN 20 2>$null | Out-Null
        powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 99 2>$null | Out-Null
    } else {
        # Дневной режим: 100% полная мощь Xeon
        powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMIN 100 2>$null | Out-Null
        powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 100 2>$null | Out-Null
    }
    powercfg /setacvalueindex SCHEME_CURRENT SUB_PCIEXPRESS ASPM 0 2>$null | Out-Null
    # Анти-вылет при AFK: не гасить экран, не засыпать, не отключать USB
    powercfg /change standby-timeout-ac 0 2>$null | Out-Null
    powercfg /change hibernate-timeout-ac 0 2>$null | Out-Null
    powercfg /change monitor-timeout-ac 0 2>$null | Out-Null
    powercfg /setacvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0 2>$null | Out-Null
    powercfg /setactive SCHEME_CURRENT 2>$null | Out-Null

    # 2. Точный игровой таймер Windows 1 мс (как в ISLC)
    try { [void][PCHelper.TimerRes]::SetGamingTimer($true) } catch {}

    # 3. Ставим на паузу Windows Update и индексацию диска (чтобы не тормозили игру)
    $script:PausedServices.Clear()
    foreach ($svcName in @('WSearch', 'wuauserv')) {
        try {
            $svc = Get-Service -Name $svcName -ErrorAction SilentlyContinue
            if ($svc -and $svc.Status -eq 'Running') {
                Stop-Service -Name $svcName -Force -ErrorAction SilentlyContinue
                [void]$script:PausedServices.Add($svcName)
            }
        } catch {}
    }

    # 4. Стартовая очистка резервной ОЗУ (Standby List) при запуске игры
    $res = Invoke-StandbyMemoryPurge
    $script:LastPurgeTime = Get-Date
    if ($res.Success) { $script:SessionPurges++ }

    Update-TrayVisuals
}

function Exit-GameMode {
    if (-not $script:IsGameModeActive) { return }
    $script:IsGameModeActive = $false

    # 1. Выключаем игровой таймер 1 мс (возвращаем стандарт Windows 15.6 мс)
    try { [void][PCHelper.TimerRes]::SetGamingTimer($false) } catch {}

    # 2. Возвращаем Тихий обычный режим (Сбалансированная, 5% мин. частота CPU — кулер Xeon отдыхает!)
    powercfg /setactive $script:BalancedGuid 2>$null | Out-Null
    powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMIN 5 2>$null | Out-Null
    powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 100 2>$null | Out-Null
    powercfg /change monitor-timeout-ac 15 2>$null | Out-Null
    powercfg /change standby-timeout-ac 30 2>$null | Out-Null
    powercfg /setactive SCHEME_CURRENT 2>$null | Out-Null

    # 3. Возвращаем Windows Search и Windows Update (пусть спокойно обновляются на YouTube)
    foreach ($svcName in $script:PausedServices) {
        try { Start-Service -Name $svcName -ErrorAction SilentlyContinue } catch {}
    }
    $script:PausedServices.Clear()

    Update-TrayVisuals
}

function Invoke-WeeklyQuietCleanupIfDue {
    if ($script:IsGameModeActive) { return }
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

        # Тихо чистим только %TEMP% и старые дампы ошибок (личные файлы и Корзину никогда не трогаем!)
        foreach ($folder in @($env:TEMP, "$env:ProgramData\Microsoft\Windows\WER\ReportArchive", "$env:LOCALAPPDATA\CrashDumps")) {
            if ([string]::IsNullOrWhiteSpace($folder) -or -not (Test-Path -LiteralPath $folder)) { continue }
            Get-ChildItem -LiteralPath $folder -File -Recurse -Force -ErrorAction SilentlyContinue |
                Where-Object { ((Get-Date) - $_.LastWriteTime).TotalHours -gt 24 } |
                ForEach-Object { try { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue } catch {} }
        }
        [System.IO.File]::WriteAllText($script:WeeklyPath, (Get-Date).ToString('o'), [System.Text.UTF8Encoding]::new($false))
    } catch {}
}

function Test-GameRunning {
    # Следим именно за процессами игры (а не просто открытым лаунчером!)
    $p = @(Get-Process -Name 'GTA5', 'GTA5_Enhanced', 'ragemp_v', 'altv' -ErrorAction SilentlyContinue)
    return ($p.Count -gt 0)
}

# --- Создаём иконку и меню в трее возле часов ---
$script:IconIdle  = New-TrayCircleIcon -HexColor '#475569'  # Спокойный серо-синий (Обычный режим)
$script:IconGame  = New-TrayCircleIcon -HexColor '#10B981'  # Ярко-зелёный (Игровой: Полная мощь)
$script:IconNight = New-TrayCircleIcon -HexColor '#06B6D4'  # Бирюзовый (Игровой: Ночной тихий)

$script:Notify = New-Object System.Windows.Forms.NotifyIcon
$script:Notify.Icon    = $script:IconIdle
$script:Notify.Visible = $true

$menu = New-Object System.Windows.Forms.ContextMenuStrip

$miStatus = New-Object System.Windows.Forms.ToolStripMenuItem('Режим: Обычный (Тихий)')
$miStatus.Enabled = $false

$miDayMode = New-Object System.Windows.Forms.ToolStripMenuItem('Профиль игры: Полная мощь (Днём)')
$miNightMode = New-Object System.Windows.Forms.ToolStripMenuItem('Профиль игры: Тихий (Ночью — тише CPU)')

$miPurgeNow = New-Object System.Windows.Forms.ToolStripMenuItem('Очистить резервную ОЗУ сейчас')
$miCloseBrowsers = New-Object System.Windows.Forms.ToolStripMenuItem('Закрыть браузеры (освободить ОЗУ перед игрой)')
$miManualToggle = New-Object System.Windows.Forms.ToolStripMenuItem('Включить Игровой режим вручную')

$miOpenUi = New-Object System.Windows.Forms.ToolStripMenuItem('Открыть окно PC-Helper')
$miUpdate = New-Object System.Windows.Forms.ToolStripMenuItem('Проверить обновления с GitHub')
$miExit   = New-Object System.Windows.Forms.ToolStripMenuItem('Выйти из трея (до перезагрузки)')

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

    if ($script:IsGameModeActive) {
        if ($script:Config.NightQuietMode) {
            $script:Notify.Icon = $script:IconNight
            $miStatus.Text = 'Режим: ИГРОВОЙ (Ночной тихий)'
            $tip = "PC-Helper: ИГРОВОЙ (Ночной) • ОЗУ: $($snap.FreeGb)/$($snap.TotalGb) ГБ"
        } else {
            $script:Notify.Icon = $script:IconGame
            $miStatus.Text = 'Режим: ИГРОВОЙ (Полная мощь)'
            $tip = "PC-Helper: ИГРОВОЙ (Макс) • ОЗУ: $($snap.FreeGb)/$($snap.TotalGb) ГБ"
        }
        $miManualToggle.Text = 'Вернуть Тихий режим вручную'
    } else {
        $script:Notify.Icon = $script:IconIdle
        $miStatus.Text = 'Режим: Обычный (Тихий — ждём игру)'
        $tip = "PC-Helper: Тихий режим • ОЗУ: $($snap.FreeGb)/$($snap.TotalGb) ГБ"
        $miManualToggle.Text = 'Включить Игровой режим вручную'
    }
    # Ограничение WinForms NotifyIcon.Text — максимум 63 символа!
    if ($tip.Length -gt 63) { $tip = $tip.Substring(0, 63) }
    $script:Notify.Text = $tip
}

# Обработчики меню трея
$miDayMode.Add_Click({
    $script:Config.NightQuietMode = $false
    Save-GuardConfig -NightQuietMode $false
    if ($script:IsGameModeActive) {
        powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMIN 100 2>$null | Out-Null
        powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 100 2>$null | Out-Null
        powercfg /setactive SCHEME_CURRENT 2>$null | Out-Null
    }
    Update-TrayVisuals
})

$miNightMode.Add_Click({
    $script:Config.NightQuietMode = $true
    Save-GuardConfig -NightQuietMode $true
    if ($script:IsGameModeActive) {
        powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMIN 20 2>$null | Out-Null
        powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 99 2>$null | Out-Null
        powercfg /setactive SCHEME_CURRENT 2>$null | Out-Null
    }
    Update-TrayVisuals
})

$miPurgeNow.Add_Click({
    $res = Invoke-StandbyMemoryPurge
    if ($res.Success) { $script:SessionPurges++ }
    $script:Notify.ShowBalloonTip(2500, 'PC-Helper — Память', $res.Message, [System.Windows.Forms.ToolTipIcon]::Info)
    Update-TrayVisuals
})

$miCloseBrowsers.Add_Click({
    $browsers = @('browser', 'chrome', 'msedge', 'opera', 'firefox', 'brave')
    $closed = 0
    foreach ($b in $browsers) {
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
    if ($script:IsGameModeActive) {
        $script:ManualOverride = $false
        Exit-GameMode
    } else {
        $script:ManualOverride = $true
        Enter-GameMode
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
    # Запускаем обновление отдельным фоновым процессом, чтобы TrayGuard мог корректно перезапуститься сам
    $updaterCmd = ". '$($script:AppDir)\Updater.ps1'; Invoke-GitHubSelfUpdate -AppDir '$($script:AppDir)' -RootDir '$($script:RootDir)' | Out-Null"
    Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-Command', $updaterCmd)
})

$miExit.Add_Click({
    Exit-GameMode
    $script:Timer.Stop()
    $script:Notify.Visible = $false
    $script:Notify.Dispose()
    [System.Windows.Forms.Application]::Exit()
})

# Главный лёгкий цикл проверки раз в 4 секунды (0% CPU)
$script:TickCount = 0
$script:Timer = New-Object System.Windows.Forms.Timer
$script:Timer.Interval = 4000
$script:Timer.Add_Tick({
    $script:TickCount++
    $gameRunning = Test-GameRunning

    if ($gameRunning -or $script:ManualOverride) {
        if (-not $script:IsGameModeActive) {
            Enter-GameMode
        } else {
            # Во время игры: авто-очистка Standby List (как ISLC), если свободной ОЗУ < 2.5 ГБ
            $snap = Get-RamStatusSnapshot
            $secs = ((Get-Date) - $script:LastPurgeTime).TotalSeconds
            if ($snap.FreeMb -gt 0 -and $snap.FreeMb -lt 2560 -and $secs -ge 60) {
                $r = Invoke-StandbyMemoryPurge
                $script:LastPurgeTime = Get-Date
                if ($r.Success) { $script:SessionPurges++ }
            }
        }
    } else {
        if ($script:IsGameModeActive) {
            Exit-GameMode
        }
        # Раз в ~10 минут в тихом режиме проверяем, не пора ли сделать недельную тихую очистку Temp
        if (($script:TickCount % 150) -eq 10) {
            Invoke-WeeklyQuietCleanupIfDue
        }
    }

    if (($script:TickCount % 3) -eq 0) {
        Update-TrayVisuals
    }
})

# При запуске агента сразу ставим Тихий обычный режим (если игра не запущена)
if (Test-GameRunning) {
    Enter-GameMode
} else {
    powercfg /setactive $script:BalancedGuid 2>$null | Out-Null
    powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMIN 5 2>$null | Out-Null
    powercfg /setactive SCHEME_CURRENT 2>$null | Out-Null
    Update-TrayVisuals
}

$script:Timer.Start()
[System.Windows.Forms.Application]::Run()
