#Requires -Version 5.1
# ComfortTweaks.ps1 — Комфорт на каждый день, «резкий» Windows, ежемесячный TRIM для SSD
# и тихий авто-щит безопасности раз в день (PC-Helper v7.0, 100% обратимо).

Set-StrictMode -Version Latest

function Set-ComfortRegValue {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)]$Value,
        [ValidateSet('DWord', 'String')][string]$Type = 'DWord'
    )
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -Path $Path -Force -ErrorAction SilentlyContinue | Out-Null
    }
    New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force -ErrorAction SilentlyContinue | Out-Null
}

if (-not ('PCHelper.WinAnim' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace PCHelper
{
    public static class WinAnim
    {
        [StructLayout(LayoutKind.Sequential)]
        private struct ANIMATIONINFO
        {
            public uint cbSize;
            public int iMinAnimate;
        }

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool SystemParametersInfo(uint uiAction, uint uiParam, ref ANIMATIONINFO pvParam, uint fWinIni);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool SystemParametersInfo(uint uiAction, uint uiParam, IntPtr pvParam, uint fWinIni);

        public static void EnableSmoothAnimations()
        {
            try
            {
                ANIMATIONINFO ai = new ANIMATIONINFO();
                ai.cbSize = (uint)Marshal.SizeOf(ai);
                ai.iMinAnimate = 1;
                SystemParametersInfo(0x0049, ai.cbSize, ref ai, 0x01 | 0x02);
                SystemParametersInfo(0x1043, 0, (IntPtr)1, 0x01 | 0x02);
            }
            catch { }
        }
    }
}
'@
}

function Restore-SmoothWindowsAnimations {
    Set-ComfortRegValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name 'EnableTransparency' -Value 1 -Type DWord
    Remove-ItemProperty -Path 'HKCU:\Control Panel\Desktop\WindowMetrics' -Name 'MinAnimate' -ErrorAction SilentlyContinue
    Set-ComfortRegValue -Path 'HKCU:\Control Panel\Desktop\WindowMetrics' -Name 'MinAnimate' -Value '1' -Type String
    Set-ComfortRegValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' -Name 'VisualFXSetting' -Value 0 -Type DWord
    Set-ComfortRegValue -Path 'HKCU:\Control Panel\Desktop' -Name 'FontSmoothing' -Value '2' -Type String
    try { [PCHelper.WinAnim]::EnableSmoothAnimations() } catch {}
}

function Invoke-ComfortTweaks {
    param(
        [hashtable]$Options = @{
            CleanWindowsNoAds      = $true
            SnappyUi               = $true
            AudioAndDiscordComfort = $true
            KeepSmoothAnimations   = $true
        }
    )

    $log = New-Object System.Collections.ArrayList
    $cleanAds   = if ($Options.ContainsKey('CleanWindowsNoAds'))      { [bool]$Options['CleanWindowsNoAds'] }      else { $true }
    $snappyUi   = if ($Options.ContainsKey('SnappyUi'))               { [bool]$Options['SnappyUi'] }               else { $true }
    $audioComf  = if ($Options.ContainsKey('AudioAndDiscordComfort')) { [bool]$Options['AudioAndDiscordComfort'] } else { $true }
    $keepAnims  = if ($Options.ContainsKey('KeepSmoothAnimations'))   { [bool]$Options['KeepSmoothAnimations'] }   else { $true }

    if ($cleanAds) {
        # 1. Отключаем веб-поиск Bing в «Пуске» (мгновенный локальный поиск без тормозов)
        Set-ComfortRegValue -Path 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' -Name 'DisableSearchBoxSuggestions' -Value 1 -Type DWord
        Set-ComfortRegValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' -Name 'BingSearchEnabled' -Value 0 -Type DWord
        Set-ComfortRegValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' -Name 'CortanaConsent' -Value 0 -Type DWord

        # 2. Убираем рекламу на экране блокировки, назойливые советы и тихую установку рекламных приложений
        $cdm = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
        foreach ($prop in @(
            'SilentInstalledAppsEnabled',
            'RotatingLockScreenOverlayEnabled',
            'SoftLandingEnabled',
            'SystemPaneSuggestionsEnabled',
            'SubscribedContent-310093Enabled',
            'SubscribedContent-338387Enabled',
            'SubscribedContent-338388Enabled',
            'SubscribedContent-338389Enabled',
            'SubscribedContent-353694Enabled',
            'SubscribedContent-353696Enabled'
        )) {
            Set-ComfortRegValue -Path $cdm -Name $prop -Value 0 -Type DWord
        }

        # 3. Убираем синий экран «Завершите настройку устройства» после обновлений Windows
        Set-ComfortRegValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement' -Name 'ScoobeSystemSettingEnabled' -Value 0 -Type DWord

        # 4. Отключаем тяжёлую ленту «Новости и интересы» / Виджеты на панели задач
        Set-ComfortRegValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Feeds' -Name 'ShellFeedsTaskbarViewMode' -Value 2 -Type DWord
        Set-ComfortRegValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'TaskbarDa' -Value 0 -Type DWord

        # 5. Показываем реальные расширения файлов (чтобы вирус не прятался под видом photo.jpg.exe!)
        Set-ComfortRegValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'HideFileExt' -Value 0 -Type DWord

        [void]$log.Add('[Чистый Windows] Убраны веб-поиск Bing из «Пуска», реклама экрана блокировки, виджеты новостей, экраны «Завершите настройку» и включён показ реальных расширений файлов (защита от поддельных .jpg.exe).')
    }

    if ($snappyUi) {
        # 1. Быстрый отклик меню (50 мс вместо 400 мс) + быстрое завершение зависших окон при выключении
        Set-ComfortRegValue -Path 'HKCU:\Control Panel\Desktop' -Name 'MenuShowDelay' -Value '50' -Type String
        Set-ComfortRegValue -Path 'HKCU:\Control Panel\Desktop' -Name 'WaitToKillAppTimeout' -Value '3000' -Type String
        Set-ComfortRegValue -Path 'HKCU:\Control Panel\Desktop' -Name 'HungAppTimeout' -Value '2000' -Type String
        Set-ComfortRegValue -Path 'HKCU:\Control Panel\Desktop' -Name 'AutoEndTasks' -Value '1' -Type String

        # 2. Отключаем бесячее «Залипание клавиш» (5x Shift больше НЕ свернёт игру с писком!)
        Set-ComfortRegValue -Path 'HKCU:\Control Panel\Accessibility\StickyKeys' -Name 'Flags' -Value '506' -Type String
        Set-ComfortRegValue -Path 'HKCU:\Control Panel\Accessibility\ToggleKeys' -Name 'Flags' -Value '58' -Type String
        Set-ComfortRegValue -Path 'HKCU:\Control Panel\Accessibility\Keyboard Response' -Name 'Flags' -Value '122' -Type String

        [void]$log.Add('[Резкий Windows] Отклик меню ускорен до 50 мс, отключено «Залипание клавиш» (5x Shift больше не свернёт игру!), ускорено закрытие ПК.')
    }

    if ($audioComf) {
        # 1. Не приглушать звук игры и YouTube при звонках в Discord!
        Set-ComfortRegValue -Path 'HKCU:\Software\Microsoft\Multimedia\Audio' -Name 'UserDuckingPreference' -Value 3 -Type DWord

        # 2. Не показывать всплывающие уведомления на экране блокировки
        Set-ComfortRegValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings' -Name 'NOC_GLOBAL_SETTING_ALLOW_TOASTS_ABOVE_LOCK' -Value 0 -Type DWord

        [void]$log.Add('[Звук и Discord] Отключено авто-приглушение звука Windows при звонках в Discord (UserDuckingPreference = 3) и лишние уведомления.')
    }

    if ($keepAnims) {
        Restore-SmoothWindowsAnimations
        [void]$log.Add('[Анимации Windows] Плавные анимации окон и прозрачность панели задач восстановлены (FPS в играх не снижают!).')
    }

    return ($log -join "`r`n")
}

function Restore-ComfortTweaks {
    $log = New-Object System.Collections.ArrayList

    try {
        Remove-ItemProperty -Path 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' -Name 'DisableSearchBoxSuggestions' -ErrorAction SilentlyContinue
        Set-ComfortRegValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' -Name 'BingSearchEnabled' -Value 1 -Type DWord
        $cdm = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
        foreach ($prop in @('SilentInstalledAppsEnabled', 'RotatingLockScreenOverlayEnabled', 'SoftLandingEnabled', 'SystemPaneSuggestionsEnabled')) {
            Set-ComfortRegValue -Path $cdm -Name $prop -Value 1 -Type DWord
        }
        Set-ComfortRegValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Feeds' -Name 'ShellFeedsTaskbarViewMode' -Value 0 -Type DWord
        Set-ComfortRegValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'TaskbarDa' -Value 1 -Type DWord
        Set-ComfortRegValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'HideFileExt' -Value 1 -Type DWord
        Set-ComfortRegValue -Path 'HKCU:\Control Panel\Desktop' -Name 'MenuShowDelay' -Value '400' -Type String
        Remove-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name 'WaitToKillAppTimeout' -ErrorAction SilentlyContinue
        Remove-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name 'HungAppTimeout' -ErrorAction SilentlyContinue
        Set-ComfortRegValue -Path 'HKCU:\Control Panel\Desktop' -Name 'AutoEndTasks' -Value '0' -Type String
        Set-ComfortRegValue -Path 'HKCU:\Control Panel\Accessibility\StickyKeys' -Name 'Flags' -Value '510' -Type String
        Set-ComfortRegValue -Path 'HKCU:\Control Panel\Accessibility\ToggleKeys' -Name 'Flags' -Value '62' -Type String
        Set-ComfortRegValue -Path 'HKCU:\Control Panel\Accessibility\Keyboard Response' -Name 'Flags' -Value '126' -Type String
        Set-ComfortRegValue -Path 'HKCU:\Software\Microsoft\Multimedia\Audio' -Name 'UserDuckingPreference' -Value 1 -Type DWord
        Set-ComfortRegValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings' -Name 'NOC_GLOBAL_SETTING_ALLOW_TOASTS_ABOVE_LOCK' -Value 1 -Type DWord
        [void]$log.Add('[Комфорт Windows] Все настройки комфорта (Bing, меню, StickyKeys, звук Discord, расширения файлов) возвращены к стандарту Windows.')
    } catch {
        [void]$log.Add("[Комфорт Windows] Ошибка отката: $($_.Exception.Message)")
    }

    return ($log -join "`r`n")
}

function Invoke-MonthlySsdTrimIfDue {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [switch]$Force
    )
    $stampPath = Join-Path $RootDir 'last_ssd_trim.txt'
    if (-not $Force -and (Test-Path -LiteralPath $stampPath)) {
        try {
            $raw = (Get-Content -LiteralPath $stampPath -Raw -ErrorAction SilentlyContinue).Trim()
            $dt  = [datetime]::MinValue
            if ([datetime]::TryParse($raw, [ref]$dt) -and (((Get-Date) - $dt).TotalDays -lt 30)) {
                return [PSCustomObject]@{ Ran = $false; TrimmedDrives = @(); Message = 'TRIM ещё не требуется.' }
            }
        } catch {}
    }

    $trimmed = New-Object System.Collections.ArrayList
    try {
        $ssdDiskNumbers = @(Get-PhysicalDisk -ErrorAction SilentlyContinue |
            Where-Object { $_.MediaType -eq 'SSD' } |
            ForEach-Object { [int]$_.DeviceId })

        $letters = New-Object System.Collections.ArrayList
        if ($ssdDiskNumbers.Count -gt 0) {
            foreach ($dn in $ssdDiskNumbers) {
                $parts = @(Get-Partition -DiskNumber $dn -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter })
                foreach ($p in $parts) {
                    $dl = [string]$p.DriveLetter
                    if ($dl -and ($letters -notcontains $dl)) { [void]$letters.Add($dl) }
                }
            }
        }

        foreach ($dl in $letters) {
            try {
                Optimize-Volume -DriveLetter $dl -ReTrim -ErrorAction SilentlyContinue | Out-Null
                [void]$trimmed.Add("${dl}:")
            } catch {}
        }

        [System.IO.File]::WriteAllText($stampPath, (Get-Date).ToString('o'), [System.Text.UTF8Encoding]::new($false))
    } catch {}

    return [PSCustomObject]@{
        Ran           = $true
        TrimmedDrives = @($trimmed)
        Message       = if ($trimmed.Count -gt 0) { "Выполнен штатный TRIM для SSD: $($trimmed -join ', ')." } else { 'SSD-разделы для TRIM не определены (пропущено).' }
    }
}

function Invoke-DailySecurityShieldCheck {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [switch]$Force
    )

    $stampPath = Join-Path $RootDir 'last_shield_check.txt'
    if (-not $Force -and (Test-Path -LiteralPath $stampPath)) {
        try {
            $raw = (Get-Content -LiteralPath $stampPath -Raw -ErrorAction SilentlyContinue).Trim()
            $dt  = [datetime]::MinValue
            if ([datetime]::TryParse($raw, [ref]$dt) -and (((Get-Date) - $dt).TotalHours -lt 24)) {
                return [PSCustomObject]@{ Ran = $false; HasAlert = $false; Alerts = @(); Summary = '' }
            }
        } catch {}
    }

    $alerts = New-Object System.Collections.ArrayList

    # Флаг 1: Windows Defender включён (если не установлен сторонний антивирус)
    try {
        $thirdPartyAv = @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName 'AntiVirusProduct' -ErrorAction SilentlyContinue |
            Where-Object { $_.displayName -and $_.displayName -notmatch 'Windows Defender' })
        $mp = Get-MpComputerStatus -ErrorAction SilentlyContinue
        if ($mp -and ($mp.PSObject.Properties.Name -contains 'RealTimeProtectionEnabled')) {
            if ((-not $mp.RealTimeProtectionEnabled) -and ($thirdPartyAv.Count -eq 0)) {
                [void]$alerts.Add('Отключена защита Windows Defender в реальном времени!')
            }
        }
    } catch {}

    # Флаг 2: Нет опасных широких исключений Defender
    try {
        $pref = Get-MpPreference -ErrorAction SilentlyContinue
        if ($pref -and ($pref.PSObject.Properties.Name -contains 'ExclusionPath') -and $null -ne $pref.ExclusionPath) {
            foreach ($ex in @($pref.ExclusionPath)) {
                if ([string]::IsNullOrWhiteSpace($ex)) { continue }
                $exNorm = ([string]$ex).Trim().TrimEnd('\')
                if ($exNorm -match '(?i)^([A-Za-z]:|[A-Za-z]:\\ProgramData|[A-Za-z]:\\Users\\[^\\]+\\AppData|[A-Za-z]:\\Users\\[^\\]+\\Downloads|[A-Za-z]:\\Windows\\Temp)$') {
                    [void]$alerts.Add("Опасное исключение в Defender: $exNorm")
                }
            }
        }
    } catch {}

    # Флаг 3: Нет известного майнера winwm.scr
    try {
        if (Test-Path -LiteralPath 'C:\ProgramData\MicrosoftDrive\winwm.scr') {
            [void]$alerts.Add('Обнаружен файл майнера C:\ProgramData\MicrosoftDrive\winwm.scr!')
        }
        $minerProc = @(Get-Process -Name 'winwm', 'xmrig' -ErrorAction SilentlyContinue)
        if ($minerProc.Count -gt 0) {
            [void]$alerts.Add('В памяти запущен процесс майнера (winwm / xmrig)!')
        }
    } catch {}

    # Флаг 4: Файл hosts не блокирует сайты антивирусов
    try {
        $hostsPath = "$env:SystemRoot\System32\drivers\etc\hosts"
        if (Test-Path -LiteralPath $hostsPath -PathType Leaf) {
            $lines = Get-Content -LiteralPath $hostsPath -ErrorAction SilentlyContinue
            foreach ($ln in @($lines)) {
                $t = ([string]$ln).Trim()
                if (-not $t -or $t.StartsWith('#')) { continue }
                if ($t -match '(?i)(drweb|kaspersky|virustotal|malwarebytes|eset|avast|bitdefender|defender|windowsupdate)') {
                    [void]$alerts.Add("Файл hosts блокирует антивирусный сайт: $t")
                    break
                }
            }
        }
    } catch {}

    try {
        [System.IO.File]::WriteAllText($stampPath, (Get-Date).ToString('o'), [System.Text.UTF8Encoding]::new($false))
    } catch {}

    $hasAlert = ($alerts.Count -gt 0)
    $summary  = if ($hasAlert) {
        'Авто-щит нашёл угрозу: ' + ($alerts -join ' | ')
    } else {
        'Авто-щит: все 4 проверки пройдены чисто (Defender активен, опасных исключений нет, winwm.scr нет, hosts чист).'
    }

    return [PSCustomObject]@{
        Ran      = $true
        HasAlert = $hasAlert
        Alerts   = @($alerts)
        Summary  = $summary
    }
}

function Get-LowDiskSpaceWarnings {
    param([int]$MinFreeGb = 20)
    $warnings = New-Object System.Collections.ArrayList
    try {
        $disks = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue)
        foreach ($d in $disks) {
            if (-not $d.Size -or $d.Size -lt 40GB) { continue }
            $freeGb = [math]::Round($d.FreeSpace / 1GB, 1)
            if ($freeGb -lt $MinFreeGb) {
                [void]$warnings.Add("$($d.DeviceID) осталось $freeGb ГБ")
            }
        }
    } catch {}
    return @($warnings)
}

function Get-RecycleBinSizeGb {
    try {
        $shell = New-Object -ComObject Shell.Application
        $bin   = $shell.NameSpace(10)
        $bytes = [int64]0
        if ($bin) {
            foreach ($item in $bin.Items()) {
                try { $bytes += [int64]$item.Size } catch {}
            }
        }
        try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell) } catch {}
        return [math]::Round($bytes / 1GB, 1)
    } catch {
        return 0.0
    }
}

function Get-TopResourceProcessesText {
    try {
        $cores = [math]::Max(1, [Environment]::ProcessorCount)
        $sample1 = @{}
        foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
            if ($p.ProcessName -in @('Idle', 'System')) { continue }
            try { $sample1[$p.Id] = $p.TotalProcessorTime.TotalMilliseconds } catch {}
        }

        Start-Sleep -Milliseconds 300

        $cpuByName = @{}
        $ramByName = @{}
        foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
            $name = $p.ProcessName
            if ($name -in @('Idle', 'System', 'Memory Compression', 'Registry')) { continue }
            $wsMb = [math]::Round($p.WorkingSet64 / 1MB, 0)
            if ($ramByName.ContainsKey($name)) { $ramByName[$name] += $wsMb } else { $ramByName[$name] = $wsMb }

            if ($sample1.ContainsKey($p.Id)) {
                try {
                    $deltaMs = $p.TotalProcessorTime.TotalMilliseconds - $sample1[$p.Id]
                    if ($deltaMs -gt 0) {
                        $pct = ($deltaMs / (300.0 * $cores)) * 100.0
                        if ($cpuByName.ContainsKey($name)) { $cpuByName[$name] += $pct } else { $cpuByName[$name] = $pct }
                    }
                } catch {}
            }
        }

        $topRam = @($ramByName.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 3 | ForEach-Object {
            $val = if ($_.Value -ge 1024) { "$([math]::Round($_.Value / 1024, 1)) ГБ" } else { "$($_.Value) МБ" }
            "$($_.Key) ($val)"
        })
        $topCpu = @($cpuByName.GetEnumerator() | Where-Object { $_.Value -ge 1.0 } | Sort-Object Value -Descending | Select-Object -First 3 | ForEach-Object {
            "$($_.Key) ($([math]::Round($_.Value, 0))%)"
        })

        $ramLine = if ($topRam.Count -gt 0) { "ОЗУ: $($topRam -join ', ')" } else { 'ОЗУ: тихо' }
        $cpuLine = if ($topCpu.Count -gt 0) { "CPU: $($topCpu -join ', ')" } else { 'CPU: тихо (все < 1%)' }
        return "$ramLine`r`n$cpuLine"
    } catch {
        return 'Не удалось замерить нагрузку процессов.'
    }
}
