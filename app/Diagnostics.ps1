#Requires -Version 5.1
# Diagnostics.ps1 — Доскональная поведенческая диагностика следов ратников, майнеров,
# скрытого закрепления и проблем железа под FPS (только чтение — ничего не удаляет).

Set-StrictMode -Version Latest

function New-DiagItem {
    param(
        [string]$Category,
        [string]$Title,
        [ValidateSet('OK', 'WARN', 'ALERT', 'INFO')]
        [string]$Severity,
        [string]$Summary,
        [string]$Details = '',
        [ValidateSet('RAT', 'MINER', 'OTHER', 'FPS')]
        [string]$ThreatArea = 'OTHER'
    )
    return [PSCustomObject]@{
        Category   = $Category
        Title      = $Title
        Severity   = $Severity
        Summary    = $Summary
        Details    = $Details
        ThreatArea = $ThreatArea
    }
}

function Test-FileSignedSafe {
    param([string]$FilePath)
    if ([string]::IsNullOrWhiteSpace($FilePath) -or -not (Test-Path -LiteralPath $FilePath -PathType Leaf)) {
        return 'Файл не найден на диске'
    }
    try {
        $sig = Get-AuthenticodeSignature -LiteralPath $FilePath -ErrorAction Stop
        if ($sig.Status -eq 'Valid') {
            $signer = 'неизвестен'
            if ($sig.SignerCertificate -and $sig.SignerCertificate.Subject) {
                if ($sig.SignerCertificate.Subject -match 'CN=([^,]+)') {
                    $signer = $Matches[1].Trim('"')
                }
            }
            return "Подписан ($signer)"
        }
        return "НЕ подписан ($($sig.Status))"
    } catch {
        return 'Ошибка проверки подписи'
    }
}

function Get-GpuUsagePercentSafe {
    try {
        $counters = Get-Counter '\GPU Engine(*)\Utilization Percentage' -ErrorAction Stop
        $samples = @($counters.CounterSamples | Where-Object {
            $_.InstanceName -match '(?i)engtype_(3D|Compute|Cuda|Copy)' -and $_.CookedValue -gt 0
        })
        if ($samples.Count -eq 0) { return 0.0 }
        $sum = ($samples | Measure-Object -Property CookedValue -Sum).Sum
        if ($sum -gt 100) { $sum = 100 }
        return [math]::Round([double]$sum, 1)
    } catch {
        return -1.0
    }
}

function Get-ShortcutTargetSafe {
    param([string]$LnkPath)
    try {
        $wsh = New-Object -ComObject WScript.Shell
        $sc = $wsh.CreateShortcut($LnkPath)
        $target = "$($sc.TargetPath) $($sc.Arguments)".Trim()
        [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($wsh)
        return $target
    } catch {
        return $LnkPath
    }
}

function Invoke-SecurityDiagnostics {
    param([scriptblock]$OnProgress)

    $items        = New-Object System.Collections.ArrayList
    $rawSections  = New-Object System.Collections.ArrayList
    $ratReasons   = New-Object System.Collections.ArrayList
    $minerReasons = New-Object System.Collections.ArrayList
    $otherReasons = New-Object System.Collections.ArrayList
    # Храним уровни в хэш-таблице (по ссылке), чтобы дочерние блоки всегда обновляли их надёжно
    $levels       = @{ Rat = 0; Miner = 0; Other = 0 }

    $raiseRat = {
        param([int]$lvl, [string]$reason)
        if ($lvl -gt $levels.Rat) { $levels.Rat = $lvl }
        [void]$ratReasons.Add($reason)
    }
    $raiseMiner = {
        param([int]$lvl, [string]$reason)
        if ($lvl -gt $levels.Miner) { $levels.Miner = $lvl }
        [void]$minerReasons.Add($reason)
    }
    $raiseOther = {
        param([int]$lvl, [string]$reason)
        if ($lvl -gt $levels.Other) { $levels.Other = $lvl }
        [void]$otherReasons.Add($reason)
    }

    $sigCache = @{}
    $getSigCached = {
        param([string]$p)
        if ([string]::IsNullOrWhiteSpace($p)) { return 'Нет пути' }
        if (-not $sigCache.ContainsKey($p)) {
            $sigCache[$p] = Test-FileSignedSafe -FilePath $p
        }
        return $sigCache[$p]
    }

    # =========================================================================
    # 1. WINDOWS DEFENDER, ПОЛИТИКИ И ИСКЛЮЧЕНИЯ (любимое прикрытие майнеров/раток)
    # =========================================================================
    if ($OnProgress) { & $OnProgress 'Проверка антивируса Windows Defender и скрытых исключений...' }

    $defPoliciesBlocked = New-Object System.Collections.ArrayList
    $defPolKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender'
    if (Test-Path $defPolKey) {
        try {
            $dp = Get-ItemProperty -Path $defPolKey -ErrorAction SilentlyContinue
            if ($dp.PSObject.Properties.Name -contains 'DisableAntiSpyware' -and $dp.DisableAntiSpyware -eq 1) {
                [void]$defPoliciesBlocked.Add('Политика DisableAntiSpyware = 1 (антивирус принудительно отключён)')
            }
            if ($dp.PSObject.Properties.Name -contains 'DisableAntiVirus' -and $dp.DisableAntiVirus -eq 1) {
                [void]$defPoliciesBlocked.Add('Политика DisableAntiVirus = 1 (антивирус принудительно отключён)')
            }
        } catch {}
    }

    try {
        $mpStatus = Get-MpComputerStatus -ErrorAction Stop
        $mpPref   = Get-MpPreference -ErrorAction Stop

        $rtEnabled = [bool]$mpStatus.RealTimeProtectionEnabled
        $avEnabled = [bool]$mpStatus.AntivirusEnabled
        $exPaths   = @()
        $exProcs   = @()
        $exExts    = @()
        if ($mpPref.PSObject.Properties.Name -contains 'ExclusionPath' -and $null -ne $mpPref.ExclusionPath) {
            $exPaths = @($mpPref.ExclusionPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        }
        if ($mpPref.PSObject.Properties.Name -contains 'ExclusionProcess' -and $null -ne $mpPref.ExclusionProcess) {
            $exProcs = @($mpPref.ExclusionProcess | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        }
        if ($mpPref.PSObject.Properties.Name -contains 'ExclusionExtension' -and $null -ne $mpPref.ExclusionExtension) {
            $exExts = @($mpPref.ExclusionExtension | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        }

        $defDetails = New-Object System.Text.StringBuilder
        [void]$defDetails.AppendLine("Антивирус включён: $avEnabled | Защита в реальном времени: $rtEnabled")
        [void]$defDetails.AppendLine("Исключения по папкам ($($exPaths.Count)): $(if ($exPaths.Count -gt 0) { $exPaths -join '; ' } else { 'нет' })")
        [void]$defDetails.AppendLine("Исключения по процессам ($($exProcs.Count)): $(if ($exProcs.Count -gt 0) { $exProcs -join '; ' } else { 'нет' })")
        [void]$defDetails.AppendLine("Исключения по расширениям ($($exExts.Count)): $(if ($exExts.Count -gt 0) { $exExts -join '; ' } else { 'нет' })")
        if ($defPoliciesBlocked.Count -gt 0) {
            [void]$defDetails.AppendLine("Блокирующие политики: $($defPoliciesBlocked -join '; ')")
        }

        $dangerEx = New-Object System.Collections.ArrayList
        foreach ($p in $exPaths) {
            if ($p -match '^[A-Za-z]:\\?$' -or $p -match '(?i)\\(temp|appdata|programdata|users\\public|windows\\temp|downloads)') {
                [void]$dangerEx.Add($p)
            }
        }
        foreach ($e in $exExts) {
            if ($e -match '(?i)^\.?(exe|dll|ps1|bat|cmd|vbs|scr|sys)$') {
                [void]$dangerEx.Add("расширение .$e")
            }
        }
        foreach ($pr in $exProcs) {
            if ($pr -match '(?i)(powershell|cmd|wscript|mshta|svchost|explorer|xmrig|miner)') {
                [void]$dangerEx.Add("процесс $pr")
            }
        }

        if ($dangerEx.Count -gt 0) {
            $msg = "В исключения антивируса добавлены опасные пути/файлы: $($dangerEx -join ', '). Именно так прячутся майнеры и ратники!"
            & $raiseMiner 2 $msg
            & $raiseRat   2 $msg
            [void]$items.Add((New-DiagItem -Category 'Защита системы' -Title 'Опасные исключения в Windows Defender' -Severity 'ALERT' `
                -Summary $msg -Details $defDetails.ToString() -ThreatArea 'MINER'))
        } elseif (-not $avEnabled -or -not $rtEnabled -or $defPoliciesBlocked.Count -gt 0) {
            $msg = 'Встроенный антивирус Windows Defender отключён. Если у друга НЕ стоит другой антивирус (Kaspersky, ESET и т.п.), это очень тревожный признак!'
            & $raiseMiner 1 $msg
            & $raiseRat   1 $msg
            [void]$items.Add((New-DiagItem -Category 'Защита системы' -Title 'Windows Defender отключён' -Severity 'WARN' `
                -Summary $msg -Details $defDetails.ToString() -ThreatArea 'OTHER'))
        } elseif (($exPaths.Count + $exProcs.Count + $exExts.Count) -gt 0) {
            [void]$items.Add((New-DiagItem -Category 'Защита системы' -Title 'Исключения в Windows Defender' -Severity 'INFO' `
                -Summary "Defender работает. Есть ручные исключения ($($exPaths.Count + $exProcs.Count + $exExts.Count) шт.) — проверь в отчёте, сам ли друг их добавлял (например, для игры)." `
                -Details $defDetails.ToString() -ThreatArea 'OTHER'))
        } else {
            [void]$items.Add((New-DiagItem -Category 'Защита системы' -Title 'Windows Defender' -Severity 'OK' `
                -Summary 'Встроенный антивирус работает, скрытых исключений для вирусов нет.' `
                -Details $defDetails.ToString() -ThreatArea 'OTHER'))
        }
        [void]$rawSections.Add("=== WINDOWS DEFENDER ===`r`n$($defDetails.ToString())")
    } catch {
        [void]$items.Add((New-DiagItem -Category 'Защита системы' -Title 'Windows Defender' -Severity 'WARN' `
            -Summary 'Не удалось прочитать статус Windows Defender (возможно, установлен другой антивирус или служба остановлена вирусом).' `
            -Details $_.Exception.Message -ThreatArea 'OTHER'))
        [void]$rawSections.Add("=== WINDOWS DEFENDER ===`r`nОшибка: $($_.Exception.Message)`r`n")
    }

    # =========================================================================
    # 2. САМОЗАЩИТА ВИРУСОВ: IFEO (перехват Диспетчера задач), запреты реестра, hosts
    # =========================================================================
    if ($OnProgress) { & $OnProgress 'Проверка перехвата Диспетчера задач, файла hosts и запретов Windows...' }

    # 2a. IFEO (майнеры прописывают Debugger на taskmgr.exe / procexp.exe / av)
    $ifeoHits = New-Object System.Collections.ArrayList
    $ifeoBase = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options'
    $watchedTools = '(?i)(taskmgr|processhacker|procexp|perfmon|resmon|regedit|cmd|powershell|msconfig|mrt|defender|drweb|kaspersky|avp|malwarebytes|mbam|rkill|autoruns|hijackthis)'
    if (Test-Path $ifeoBase) {
        try {
            Get-ChildItem -Path $ifeoBase -ErrorAction SilentlyContinue | ForEach-Object {
                $subName = $_.PSChildName
                $props = Get-ItemProperty -Path $_.PSPath -ErrorAction SilentlyContinue
                if ($props -and ($props.PSObject.Properties.Name -contains 'Debugger') -and -not [string]::IsNullOrWhiteSpace($props.Debugger)) {
                    $hit = "$subName -> Debugger: $($props.Debugger)"
                    if ($subName -match $watchedTools) {
                        [void]$ifeoHits.Add("[ОПАСНО] $hit")
                    } else {
                        [void]$ifeoHits.Add($hit)
                    }
                }
            }
        } catch {}
    }

    if ($ifeoHits.Count -gt 0) {
        $hasDangerIfeo = @($ifeoHits | Where-Object { $_ -like '[ОПАСНО]*' }).Count -gt 0
        if ($hasDangerIfeo) {
            $msg = 'Найден перехват системных утилит (Диспетчера задач или антивирусов) через IFEO! Это классический признак скрытого майнера или вируса.'
            & $raiseMiner 2 $msg
            [void]$items.Add((New-DiagItem -Category 'Скрытые ловушки' -Title 'Перехват Диспетчера задач / антивирусов (IFEO)' -Severity 'ALERT' `
                -Summary $msg -Details ($ifeoHits -join "`r`n") -ThreatArea 'MINER'))
        } else {
            [void]$items.Add((New-DiagItem -Category 'Скрытые ловушки' -Title 'Записи отладчика IFEO' -Severity 'WARN' `
                -Summary "Найдены нестандартные записи IFEO ($($ifeoHits.Count) шт.) — проверь в отчёте." `
                -Details ($ifeoHits -join "`r`n") -ThreatArea 'OTHER'))
        }
    } else {
        [void]$items.Add((New-DiagItem -Category 'Скрытые ловушки' -Title 'Перехват Диспетчера задач (IFEO)' -Severity 'OK' `
            -Summary 'Перехватчиков Диспетчера задач и антивирусов не обнаружено.' `
            -Details 'Ветка Image File Execution Options чиста.' -ThreatArea 'MINER'))
    }
    [void]$rawSections.Add("=== ПЕРЕХВАТ IFEO ===`r`n$(if ($ifeoHits.Count -gt 0) { $ifeoHits -join "`r`n" } else { 'Чисто' })`r`n")

    # 2b. Блокировки реестра (DisableTaskMgr / DisableRegistryTools / DisableCMD) + Winlogon
    $locksFound = New-Object System.Collections.ArrayList
    $lockChecks = @(
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\System'; Name = 'DisableTaskMgr'; Label = 'Заблокирован Диспетчер задач' },
        @{ Path = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Policies\System'; Name = 'DisableTaskMgr'; Label = 'Заблокирован Диспетчер задач (HKLM)' },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\System'; Name = 'DisableRegistryTools'; Label = 'Заблокирован редактор реестра' },
        @{ Path = 'HKCU:\Software\Policies\Microsoft\Windows\System'; Name = 'DisableCMD'; Label = 'Заблокирована командная строка' }
    )
    foreach ($lc in $lockChecks) {
        if (Test-Path $lc.Path) {
            $v = Get-ItemProperty -Path $lc.Path -Name $lc.Name -ErrorAction SilentlyContinue
            if ($v -and $v.($lc.Name) -ge 1) {
                [void]$locksFound.Add("$($lc.Label) ($($lc.Path)\$($lc.Name))")
            }
        }
    }

    # Winlogon Shell / Userinit
    $winlogonBad = New-Object System.Collections.ArrayList
    try {
        $wl = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' -ErrorAction Stop
        $shellVal = [string]$wl.Shell
        $userinitVal = [string]$wl.Userinit
        if ($shellVal -and ($shellVal.Trim().ToLowerInvariant() -ne 'explorer.exe')) {
            [void]$winlogonBad.Add("Изменён параметр Winlogon\Shell: «$shellVal» (в норме должно быть строго «explorer.exe»)")
        }
        if ($userinitVal -and ($userinitVal.Trim().ToLowerInvariant() -notmatch '^c:\\windows\\system32\\userinit\.exe,?$')) {
            [void]$winlogonBad.Add("Изменён параметр Winlogon\Userinit: «$userinitVal» (лишняя программа запускается при входе в Windows!)")
        }
    } catch {}

    if ($winlogonBad.Count -gt 0 -or $locksFound.Count -gt 0) {
        $combined = @($winlogonBad) + @($locksFound)
        $msg = "Обнаружено вмешательство в запуск Windows или блокировка системных инструментов ($($combined.Count) шт.) — сильный признак ратника или вируса!"
        & $raiseRat 2 $msg
        [void]$items.Add((New-DiagItem -Category 'Скрытые ловушки' -Title 'Winlogon и блокировки системы' -Severity 'ALERT' `
            -Summary $msg -Details ($combined -join "`r`n") -ThreatArea 'RAT'))
    } else {
        [void]$items.Add((New-DiagItem -Category 'Скрытые ловушки' -Title 'Winlogon и системные блокировки' -Severity 'OK' `
            -Summary 'Запуск оболочки Windows (Winlogon) не подменён, Диспетчер задач и инструменты не заблокированы.' `
            -Details 'Shell = explorer.exe, Userinit в норме, запретов нет.' -ThreatArea 'RAT'))
    }

    # 2c. Файл hosts и прокси Windows
    $hostsPath = "$env:SystemRoot\System32\drivers\etc\hosts"
    try {
        $hostsLines = @(Get-Content -LiteralPath $hostsPath -ErrorAction Stop |
            Where-Object { $_ -and ($_.Trim() -ne '') -and (-not $_.Trim().StartsWith('#')) })
        $blockedAv = @($hostsLines | Where-Object { $_ -match '(?i)(drweb|kaspersky|malwarebytes|virustotal|eset|avast|avg|bitdefender|norton|microsoft|defender|windowsupdate|avira|mcafee)' })
        if ($blockedAv.Count -gt 0) {
            $msg = "В системном файле hosts заблокированы сайты антивирусов ($($blockedAv.Count) строк)! Так почти всегда делают майнеры, чтобы ты не мог скачать Dr.Web/Kaspersky."
            & $raiseMiner 2 $msg
            [void]$items.Add((New-DiagItem -Category 'Скрытые ловушки' -Title 'Блокировка антивирусов в файле hosts' -Severity 'ALERT' `
                -Summary $msg -Details ($hostsLines -join "`r`n") -ThreatArea 'MINER'))
        } elseif ($hostsLines.Count -gt 0) {
            [void]$items.Add((New-DiagItem -Category 'Скрытые ловушки' -Title 'Файл hosts' -Severity 'INFO' `
                -Summary "В файле hosts есть нестандартные записи ($($hostsLines.Count) шт.) — блокировок антивирусов среди них нет." `
                -Details ($hostsLines -join "`r`n") -ThreatArea 'OTHER'))
        } else {
            [void]$items.Add((New-DiagItem -Category 'Скрытые ловушки' -Title 'Файл hosts' -Severity 'OK' `
                -Summary 'Файл hosts абсолютно чистый.' -Details 'Сторонних перенаправлений нет.' -ThreatArea 'MINER'))
        }
        [void]$rawSections.Add("=== ФАЙЛ HOSTS ===`r`n$(if ($hostsLines.Count -gt 0) { $hostsLines -join "`r`n" } else { 'Чистый' })`r`n")
    } catch {}

    # Проверка системного прокси
    try {
        $inet = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
        if ($inet -and ($inet.PSObject.Properties.Name -contains 'ProxyEnable') -and $inet.ProxyEnable -eq 1) {
            $pSrv = if ($inet.PSObject.Properties.Name -contains 'ProxyServer') { $inet.ProxyServer } else { 'не указан' }
            $msg = "В Windows включён системный прокси-сервер ($pSrv). Если друг не пользуется VPN/прокси — трафик может перехватываться."
            & $raiseOther 1 $msg
            [void]$items.Add((New-DiagItem -Category 'Сеть и слежка' -Title 'Включён системный прокси' -Severity 'WARN' `
                -Summary $msg -Details "ProxyServer = $pSrv" -ThreatArea 'OTHER'))
        }
    } catch {}

    # =========================================================================
    # 3. СКРЫТЫЕ WMI-ПОДПИСКИ (главное тайное укрытие SilentCryptoMiner и раток!)
    # =========================================================================
    if ($OnProgress) { & $OnProgress 'Проверка скрытых WMI-подписок (тайный автозапуск майнеров)...' }

    $wmiHits = New-Object System.Collections.ArrayList
    try {
        $consumers = @(Get-CimInstance -Namespace 'root\subscription' -ClassName '__EventConsumer' -ErrorAction Stop)
        foreach ($c in $consumers) {
            # Пропускаем единственный штатный системный consumer Windows (SCM Event Log Consumer)
            if ($c.Name -eq 'SCM Event Log Consumer') { continue }
            $cmdLine = ''
            if ($c.PSObject.Properties.Name -contains 'CommandLineTemplate') { $cmdLine = [string]$c.CommandLineTemplate }
            elseif ($c.PSObject.Properties.Name -contains 'ScriptText') { $cmdLine = [string]$c.ScriptText }
            elseif ($c.PSObject.Properties.Name -contains 'ExecutablePath') { $cmdLine = [string]$c.ExecutablePath }
            [void]$wmiHits.Add("[$($c.CimClass.CimClassName)] Имя: $($c.Name) -> $cmdLine")
        }
    } catch {}

    if ($wmiHits.Count -gt 0) {
        $msg = "Найдены скрытые WMI-подписки автозапуска ($($wmiHits.Count) шт.)! Обычные программы ими почти никогда не пользуются — туда прячутся скрытые майнеры и ратники."
        & $raiseMiner 2 $msg
        & $raiseRat   2 $msg
        [void]$items.Add((New-DiagItem -Category 'Скрытые ловушки' -Title 'Скрытые WMI-подписки автозапуска' -Severity 'ALERT' `
            -Summary $msg -Details ($wmiHits -join "`r`n") -ThreatArea 'MINER'))
    } else {
        [void]$items.Add((New-DiagItem -Category 'Скрытые ловушки' -Title 'Скрытые WMI-подписки' -Severity 'OK' `
            -Summary 'Скрытых WMI-подписок (тайного автозапуска майнеров/ратников) нет.' `
            -Details 'Пространство root\subscription чисто.' -ThreatArea 'MINER'))
    }
    [void]$rawSections.Add("=== СКРЫТЫЕ WMI-ПОДПИСКИ ===`r`n$(if ($wmiHits.Count -gt 0) { $wmiHits -join "`r`n" } else { 'Чисто' })`r`n")

    # =========================================================================
    # 4. ГЛУБОКИЙ АНАЛИЗ ПРОЦЕССОВ: КОМАНДНЫЕ СТРОКИ, МАСКИРОВКА, НАГРУЗКА CPU + GPU
    # =========================================================================
    if ($OnProgress) { & $OnProgress 'Замер нагрузки процессора и видеокарты + анализ всех процессов...' }

    $cpuSamples = @()
    try {
        for ($i = 0; $i -lt 3; $i++) {
            $val = (Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Measure-Object -Property LoadPercentage -Average).Average
            if ($null -ne $val) { $cpuSamples += [double]$val }
            Start-Sleep -Milliseconds 350
        }
    } catch {}
    $avgCpu = if ($cpuSamples.Count -gt 0) { [math]::Round(($cpuSamples | Measure-Object -Average).Average, 1) } else { -1 }
    $gpuLoad = Get-GpuUsagePercentSafe

    $allCimProcs = @()
    try { $allCimProcs = @(Get-CimInstance Win32_Process -ErrorAction Stop) } catch {}

    $procByPid = @{}
    $systemNames = @('svchost', 'csrss', 'lsass', 'services', 'smss', 'wininit', 'winlogon', 'explorer', 'taskhostw', 'dwm', 'conhost', 'runtimebroker', 'sihost', 'dllhost', 'ctfmon', 'spoolsv')
    $minerCmdRegex = '(?i)(stratum\+tcp|stratum\+ssl|--donate-level|--algo\s|--coin\s|xmrig|xmr-stak|nanominer|phoenixminer|t-rex\.exe|nbminer|lolminer|gminer|teamredminer|ethash|kawpow|randomx|cryptonight|unmineable|2miners|nanopool|supportxmr|hashvault|minexmr|nicehash|pool\.minergate)'
    $ratCmdRegex   = '(?i)(powershell.*(-enc\s|-encodedcommand|frombase64string|downloadstring|iex\s|invoke-expression|-w\s+hidden|-windowstyle\s+hidden)|mshta\s+http|certutil.*-urlcache|regsvr32.*\/i:http|bitsadmin.*\/transfer)'
    $remoteRegex   = '(?i)^(anydesk|teamviewer|rustdesk|aeroadmin|ammyy|radmin|rutserv|rfusclient|meshagent|supremo|ultraviewer|tightvnc|tvnserver|parsec|screenconnect|connectwise|splashtop)'

    $spoofedProcs   = New-Object System.Collections.ArrayList
    $minerProcs     = New-Object System.Collections.ArrayList
    $scriptRatProcs = New-Object System.Collections.ArrayList
    $unsignedTemp   = New-Object System.Collections.ArrayList
    $remoteProcs    = New-Object System.Collections.ArrayList

    foreach ($cp in $allCimProcs) {
        $procByPid[[int]$cp.ProcessId] = $cp
        $pNameNoExt = [System.IO.Path]::GetFileNameWithoutExtension($cp.Name).ToLowerInvariant()
        $exePath = if ($cp.ExecutablePath) { [string]$cp.ExecutablePath } else { '' }
        $cmdLine = if ($cp.CommandLine) { [string]$cp.CommandLine } else { '' }

        if ($pNameNoExt -match $remoteRegex) {
            [void]$remoteProcs.Add("$($cp.Name) (PID $($cp.ProcessId)) -> $exePath")
        }

        # Проверка явных признаков майнера в имени/командной строке
        if (($cmdLine -match $minerCmdRegex) -or ($pNameNoExt -match '(?i)(xmrig|phoenixminer|nbminer|lolminer|gminer|teamredminer|nanominer|claymore|cpuminer)')) {
            [void]$minerProcs.Add("$($cp.Name) (PID $($cp.ProcessId)) -> $exePath | Аргументы: $cmdLine")
        }

        # Проверка скрытых скриптов-загрузчиков (кроме нашего собственного PC-Helper)
        if ($cmdLine -and ($cmdLine -match $ratCmdRegex) -and ($cmdLine -notmatch 'PC-Helper|Main\.ps1|Launcher\.ps1|TrayGuard\.ps1')) {
            [void]$scriptRatProcs.Add("$($cp.Name) (PID $($cp.ProcessId)) -> $cmdLine")
        }

        if ($exePath) {
            # Подмена системного процесса (не из Windows\System32 или без подписи Microsoft)
            if ($systemNames -contains $pNameNoExt) {
                $inWinDir = ($exePath -match '(?i)^[A-Za-z]:\\Windows\\(System32|SysWOW64|explorer\.exe|WinSxS)')
                if (-not $inWinDir) {
                    [void]$spoofedProcs.Add("$($cp.Name) (PID $($cp.ProcessId)) лежит в чужой папке: $exePath")
                }
            }
            # Неподписанные процессы из Temp / Public / скрытых папок AppData
            if ($exePath -match '(?i)\\(AppData\\Local\\Temp|Windows\\Temp|Users\\Public|ProgramData\\[^\\]+\.exe$)') {
                $sig = & $getSigCached $exePath
                if ($sig -like 'НЕ подписан*') {
                    [void]$unsignedTemp.Add("$($cp.Name) (PID $($cp.ProcessId)) [$sig] -> $exePath")
                }
            }
        }
    }

    if ($minerProcs.Count -gt 0) {
        $msg = "ОБНАРУЖЕН ЗАПУЩЕННЫЙ МАЙНЕР ($($minerProcs.Count) шт.) по имени или параметрам подключения к пулу!"
        & $raiseMiner 2 $msg
        [void]$items.Add((New-DiagItem -Category 'Процессы' -Title 'Обнаружен процесс майнера!' -Severity 'ALERT' `
            -Summary $msg -Details ($minerProcs -join "`r`n") -ThreatArea 'MINER'))
    }

    if ($spoofedProcs.Count -gt 0) {
        $msg = "Найдены процессы, маскирующиеся под Windows (вроде поддельного svchost.exe в чужой папке): $($spoofedProcs.Count) шт. Очень сильный признак ратника или майнера!"
        & $raiseRat   2 $msg
        & $raiseMiner 2 $msg
        [void]$items.Add((New-DiagItem -Category 'Процессы' -Title 'Маскировка под системные файлы Windows' -Severity 'ALERT' `
            -Summary $msg -Details ($spoofedProcs -join "`r`n") -ThreatArea 'RAT'))
    } else {
        [void]$items.Add((New-DiagItem -Category 'Процессы' -Title 'Подмена системных процессов' -Severity 'OK' `
            -Summary 'Поддельных системных процессов (ложных svchost.exe, explorer.exe и т.д.) не найдено.' `
            -Details 'Все системные процессы запущены из законных папок Windows.' -ThreatArea 'RAT'))
    }

    if ($scriptRatProcs.Count -gt 0) {
        $msg = "Прямо сейчас работает скрытый скрипт с подозрительными командами ($($scriptRatProcs.Count) шт.) — так часто работают ратники и загрузчики вирусов!"
        & $raiseRat 2 $msg
        [void]$items.Add((New-DiagItem -Category 'Процессы' -Title 'Скрытые подозрительные скрипты в памяти' -Severity 'ALERT' `
            -Summary $msg -Details ($scriptRatProcs -join "`r`n") -ThreatArea 'RAT'))
    }

    if ($unsignedTemp.Count -gt 0) {
        $msg = "Из временных или общих папок (Temp / Public) запущены программы без цифровой подписи ($($unsignedTemp.Count) шт.)."
        & $raiseRat 1 $msg
        [void]$items.Add((New-DiagItem -Category 'Процессы' -Title 'Неподписанные программы из Temp/Public' -Severity 'WARN' `
            -Summary $msg -Details ($unsignedTemp -join "`r`n") -ThreatArea 'RAT'))
    }

    # Нагрузка CPU и GPU в простое
    $topMem = @(Get-Process -ErrorAction SilentlyContinue | Sort-Object WorkingSet64 -Descending | Select-Object -First 8)
    $topMemText = ($topMem | ForEach-Object {
        $mb = [math]::Round($_.WorkingSet64 / 1MB, 0)
        $path = if ($procByPid.ContainsKey($_.Id) -and $procByPid[$_.Id].ExecutablePath) { $procByPid[$_.Id].ExecutablePath } else { 'системный' }
        "$($_.ProcessName) (PID $($_.Id)): $mb МБ | $path"
    }) -join "`r`n"

    $gpuText = if ($gpuLoad -ge 0) { "$gpuLoad%" } else { 'не удалось измерить' }
    if (($avgCpu -ge 55) -or ($gpuLoad -ge 45)) {
        $msg = "Высокая нагрузка в простое: процессор $avgCpu%, видеокарта $gpuText. Если игры и YouTube сейчас закрыты — очень похоже на скрытый майнер!"
        & $raiseMiner 2 $msg
        [void]$items.Add((New-DiagItem -Category 'Процессы' -Title 'Нагрузка процессора и видеокарты' -Severity 'ALERT' `
            -Summary $msg -Details "Топ процессов по памяти:`r`n$topMemText" -ThreatArea 'MINER'))
    } elseif (($avgCpu -ge 30) -or ($gpuLoad -ge 25)) {
        $msg = "Повышенная нагрузка: процессор $avgCpu%, видеокарта $gpuText (возможно, открыт браузер, Discord или идёт обновление Windows)."
        & $raiseMiner 1 $msg
        [void]$items.Add((New-DiagItem -Category 'Процессы' -Title 'Нагрузка процессора и видеокарты' -Severity 'WARN' `
            -Summary $msg -Details "Топ процессов по памяти:`r`n$topMemText" -ThreatArea 'MINER'))
    } else {
        [void]$items.Add((New-DiagItem -Category 'Процессы' -Title 'Нагрузка процессора и видеокарты' -Severity 'OK' `
            -Summary "В покое всё тихо: процессор ~$avgCpu%, видеокарта $gpuText (майнер в фоне не грузит железо)." `
            -Details "Топ процессов по памяти:`r`n$topMemText" -ThreatArea 'MINER'))
    }

    [void]$rawSections.Add("=== ПРОЦЕССЫ (CPU: $avgCpu% | GPU: $gpuText) ===`r`n$topMemText`r`n")
    if ($minerProcs.Count -gt 0)     { [void]$rawSections.Add("=== МАЙНЕРЫ В ПАМЯТИ ===`r`n$($minerProcs -join "`r`n")`r`n") }
    if ($spoofedProcs.Count -gt 0)   { [void]$rawSections.Add("=== ПОДДЕЛЬНЫЕ СИСТЕМНЫЕ ПРОЦЕССЫ ===`r`n$($spoofedProcs -join "`r`n")`r`n") }
    if ($scriptRatProcs.Count -gt 0) { [void]$rawSections.Add("=== СКРЫТЫЕ СКРИПТЫ ===`r`n$($scriptRatProcs -join "`r`n")`r`n") }
    if ($unsignedTemp.Count -gt 0)   { [void]$rawSections.Add("=== НЕПОДПИСАННЫЕ ИЗ TEMP/PUBLIC ===`r`n$($unsignedTemp -join "`r`n")`r`n") }

    # =========================================================================
    # 5. СЕТЕВЫЕ ПОДКЛЮЧЕНИЯ («ЗВОНКИ ДОМОЙ» РАТНИКА И ПОРТЫ МАЙНЕРОВ)
    # =========================================================================
    if ($OnProgress) { & $OnProgress 'Проверка сетевых подключений, портов ратников и подписей программ в сети...' }

    $minerPorts = @(3333, 4444, 5555, 7777, 8888, 9999, 13333, 14433, 14444, 45700)
    $ratPorts   = @(1177, 1604, 4782, 5552, 6606, 8848, 9001, 31337)

    $netAll        = New-Object System.Collections.ArrayList
    $netRatAlert   = New-Object System.Collections.ArrayList
    $netMinerAlert = New-Object System.Collections.ArrayList
    $netUnsigned   = New-Object System.Collections.ArrayList

    try {
        $conns = @(Get-NetTCPConnection -State Established -ErrorAction Stop |
            Where-Object { $_.RemoteAddress -notin @('127.0.0.1', '::1', '0.0.0.0', '::') })

        foreach ($c in $conns) {
            $owningPid = [int]$c.OwningProcess
            $pName = 'Unknown'
            $pPath = ''
            if ($procByPid.ContainsKey($owningPid)) {
                $pName = $procByPid[$owningPid].Name
                $pPath = if ($procByPid[$owningPid].ExecutablePath) { [string]$procByPid[$owningPid].ExecutablePath } else { '' }
            }
            $sig = if ($pPath) { & $getSigCached $pPath } else { 'Системный/скрыт' }
            $rPort = [int]$c.RemotePort
            $line = "$pName (PID $owningPid) -> $($c.RemoteAddress):$rPort | $sig | $pPath"
            [void]$netAll.Add($line)

            $isUnsigned = ($sig -like 'НЕ подписан*')
            $inUserTmp  = ($pPath -match '(?i)\\(AppData|Temp|ProgramData|Users\\Public)\\')

            if ($minerPorts -contains $rPort -and $isUnsigned) {
                [void]$netMinerAlert.Add("[ПОРТ МАЙНЕРА :$rPort] $line")
            } elseif ($ratPorts -contains $rPort) {
                [void]$netRatAlert.Add("[ПОРТ РАТНИКА :$rPort] $line")
            } elseif ($isUnsigned -and $inUserTmp) {
                [void]$netRatAlert.Add("[НЕПОДПИСАННАЯ ПРОГРАММА В СЕТИ] $line")
            } elseif ($isUnsigned -and $pPath) {
                [void]$netUnsigned.Add($line)
            }
        }

        # Проверяем прослушиваемые (Listen) порты от неподписанных программ из AppData/Temp (бэкдор)
        $listenSus = New-Object System.Collections.ArrayList
        $listeners = @(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
            Where-Object { $_.LocalAddress -in @('0.0.0.0', '::') })
        foreach ($l in $listeners) {
            $owningPid = [int]$l.OwningProcess
            if ($procByPid.ContainsKey($owningPid) -and $procByPid[$owningPid].ExecutablePath) {
                $pPath = [string]$procByPid[$owningPid].ExecutablePath
                if ($pPath -match '(?i)\\(AppData\\Local\\Temp|Windows\\Temp|Users\\Public)\\') {
                    $sig = & $getSigCached $pPath
                    if ($sig -like 'НЕ подписан*') {
                        [void]$listenSus.Add("$($procByPid[$owningPid].Name) слушает порт :$($l.LocalPort) | $sig | $pPath")
                    }
                }
            }
        }

        if ($netRatAlert.Count -gt 0 -or $listenSus.Count -gt 0) {
            $allRatNet = @($netRatAlert) + @($listenSus)
            $msg = "Найдены подозрительные сетевые подключения от неподписанных скрытых программ ($($allRatNet.Count) шт.)! Так ратник связывается со своим сервером."
            & $raiseRat 2 $msg
            [void]$items.Add((New-DiagItem -Category 'Сеть и слежка' -Title 'Подозрительные сетевые соединения (риск ратника!)' -Severity 'ALERT' `
                -Summary $msg -Details ($allRatNet -join "`r`n") -ThreatArea 'RAT'))
        } elseif ($netUnsigned.Count -gt 0) {
            $msg = "Есть подключения к интернету от программ без цифровой подписи ($($netUnsigned.Count) шт. — иногда это игры/лаунчеры, но лучше глянуть в отчёте)."
            & $raiseRat 1 $msg
            [void]$items.Add((New-DiagItem -Category 'Сеть и слежка' -Title 'Неподписанные программы в сети' -Severity 'WARN' `
                -Summary $msg -Details (($netUnsigned | Select-Object -First 15) -join "`r`n") -ThreatArea 'RAT'))
        } else {
            [void]$items.Add((New-DiagItem -Category 'Сеть и слежка' -Title 'Сетевые подключения' -Severity 'OK' `
                -Summary "Активных соединений: $($netAll.Count). Все программы, выходящие в сеть, имеют цифровую подпись, подозрительных портов нет." `
                -Details (($netAll | Select-Object -First 20) -join "`r`n") -ThreatArea 'RAT'))
        }

        if ($netMinerAlert.Count -gt 0) {
            $msg = "Обнаружено подключение неподписанной программы к порту майнинг-пула ($($netMinerAlert.Count) шт.)!"
            & $raiseMiner 2 $msg
            [void]$items.Add((New-DiagItem -Category 'Сеть и слежка' -Title 'Подключение к порту майнера!' -Severity 'ALERT' `
                -Summary $msg -Details ($netMinerAlert -join "`r`n") -ThreatArea 'MINER'))
        }

        [void]$rawSections.Add("=== АКТИВНЫЕ СЕТЕВЫЕ ПОДКЛЮЧЕНИЯ ($($netAll.Count)) ===`r`n$($netAll -join "`r`n")`r`n")
    } catch {
        [void]$items.Add((New-DiagItem -Category 'Сеть и слежка' -Title 'Сетевые подключения' -Severity 'INFO' `
            -Summary 'Не удалось прочитать список сетевых соединений.' -Details $_.Exception.Message -ThreatArea 'RAT'))
    }

    # Программы удалённого доступа + RDP
    $rdpDisabled = 1
    try {
        $rdpVal = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -Name 'fDenyTSConnections' -ErrorAction Stop
        $rdpDisabled = [int]$rdpVal.fDenyTSConnections
    } catch {}
    $remoteAll = New-Object System.Collections.ArrayList
    if ($rdpDisabled -eq 0) { [void]$remoteAll.Add('Включён удалённый рабочий стол Windows (RDP)') }
    foreach ($rp in $remoteProcs) { [void]$remoteAll.Add("Запущена программа удалённого доступа: $rp") }

    if ($remoteAll.Count -gt 0) {
        $msg = "На компьютере активен удалённый доступ ($($remoteAll.Count) шт.) — проверь, сам ли друг ставил эту программу."
        & $raiseRat 1 $msg
        [void]$items.Add((New-DiagItem -Category 'Сеть и слежка' -Title 'Программы удалённого доступа' -Severity 'WARN' `
            -Summary $msg -Details ($remoteAll -join "`r`n") -ThreatArea 'RAT'))
    } else {
        [void]$items.Add((New-DiagItem -Category 'Сеть и слежка' -Title 'Программы удалённого доступа' -Severity 'OK' `
            -Summary 'Удалённый рабочий стол (RDP) выключен, AnyDesk / TeamViewer / RustDesk / Radmin не запущены.' `
            -Details 'Штатных и сторонних программ удалённого управления в памяти нет.' -ThreatArea 'RAT'))
    }

    # =========================================================================
    # 6. ПЛАНИРОВЩИК ЗАДАЧ (ВСЕ ЗАДАЧИ, ВКЛЮЧАЯ ЗАМАСКИРОВАННЫЕ В \Microsoft\),
    #    АВТОЗАГРУЗКА (РЕЕСТР + ПАПКИ STARTUP) И СТОРОННИЕ СЛУЖБЫ
    # =========================================================================
    if ($OnProgress) { & $OnProgress 'Глубокая проверка Планировщика задач, папок автозагрузки и служб...' }

    $suspTasks = New-Object System.Collections.ArrayList
    $thirdPartyTasks = New-Object System.Collections.ArrayList
    try {
        $tasks = @(Get-ScheduledTask -ErrorAction Stop | Where-Object { $_.State -ne 'Disabled' })
        foreach ($t in $tasks) {
            $actParts = @()
            foreach ($act in @($t.Actions)) {
                if ($null -eq $act) { continue }
                $ex = if ($act.PSObject.Properties.Name -contains 'Execute') { [string]$act.Execute } else { '' }
                $ar = if ($act.PSObject.Properties.Name -contains 'Arguments') { [string]$act.Arguments } else { '' }
                $pair = "$ex $ar".Trim()
                if ($pair) { $actParts += $pair }
            }
            $actionsText = $actParts -join ' ; '
            if ([string]::IsNullOrWhiteSpace($actionsText)) { continue }

            $isMsPath = ($t.TaskPath -like '\Microsoft\*')
            # Пропускаем собственную доверенную задачу PC-Helper
            if ($t.TaskName -eq 'PC-Helper AutoGameMode' -and $actionsText -like '*C:\PC-Helper\app\TrayGuard.ps1*') {
                continue
            }
            $entry = "$($t.TaskPath)$($t.TaskName) -> $actionsText"
            if (-not $isMsPath) { [void]$thirdPartyTasks.Add($entry) }

            # Ловим опасные действия даже если задача замаскирована внутри \Microsoft\!
            $looksBad = ($actionsText -match '(?i)(powershell|pwsh|wscript|cscript|mshta|certutil|bitsadmin|encodedcommand| -enc |downloadstring|http://|https://|\\AppData\\Local\\Temp|\\Windows\\Temp|\\Users\\Public\\)')
            $msMasked = ($isMsPath -and ($actionsText -match '(?i)(\\AppData\\|\\Temp\\|\\Users\\Public\\|powershell|wscript|mshta|cmd\.exe\s+/c)'))

            if ($msMasked) {
                [void]$suspTasks.Add("[МАСКИРОВКА В MICROSOFT] $entry")
            } elseif (-not $isMsPath -and $looksBad) {
                [void]$suspTasks.Add($entry)
            }
        }

        $hasMsMasked = @($suspTasks | Where-Object { $_ -like '[МАСКИРОВКА В MICROSOFT]*' }).Count -gt 0
        if ($hasMsMasked) {
            $msg = "Найдена задача, замаскированная в системной ветке Microsoft, но запускающая скрипт или файл из AppData/Temp! Очень похоже на скрытый майнер/ратник."
            & $raiseMiner 2 $msg
            & $raiseRat   2 $msg
            [void]$items.Add((New-DiagItem -Category 'Автозапуск' -Title 'Замаскированные задачи в Планировщике!' -Severity 'ALERT' `
                -Summary $msg -Details ($suspTasks -join "`r`n") -ThreatArea 'MINER'))
        } elseif ($suspTasks.Count -gt 0) {
            $msg = "В Планировщике задач найдены скрипты или запуск из временных папок ($($suspTasks.Count) шт.) — обязательно посмотри список в отчёте."
            & $raiseOther 1 $msg
            [void]$items.Add((New-DiagItem -Category 'Автозапуск' -Title 'Подозрительные задачи Планировщика' -Severity 'WARN' `
                -Summary $msg -Details ($suspTasks -join "`r`n") -ThreatArea 'OTHER'))
        } else {
            [void]$items.Add((New-DiagItem -Category 'Автозапуск' -Title 'Планировщик задач Windows' -Severity 'OK' `
                -Summary "Замаскированных или скриптовых задач-ловушек не найдено (всего сторонних активных задач: $($thirdPartyTasks.Count))." `
                -Details (($thirdPartyTasks | Select-Object -First 20) -join "`r`n") -ThreatArea 'MINER'))
        }
        [void]$rawSections.Add("=== ПЛАНИРОВЩИК ЗАДАЧ (ПОДОЗРИТЕЛЬНЫЕ: $($suspTasks.Count) | СТОРОННИЕ: $($thirdPartyTasks.Count)) ===`r`n$($suspTasks -join "`r`n")`r`n--- Все сторонние ---`r`n$($thirdPartyTasks -join "`r`n")`r`n")
    } catch {
        [void]$rawSections.Add("=== ПЛАНИРОВЩИК ЗАДАЧ ===`r`nОшибка чтения: $($_.Exception.Message)`r`n")
    }

    # Автозагрузка (реестр Run/RunOnce + папки Startup)
    $autorunAll = New-Object System.Collections.ArrayList
    $autorunSus = New-Object System.Collections.ArrayList
    $runKeys = @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'
    )
    foreach ($rk in $runKeys) {
        if (-not (Test-Path $rk)) { continue }
        try {
            $props = Get-ItemProperty -Path $rk -ErrorAction Stop
            foreach ($p in $props.PSObject.Properties) {
                if ($p.Name -in @('PSPath', 'PSParentPath', 'PSChildName', 'PSDrive', 'PSProvider')) { continue }
                $val = [string]$p.Value
                $line = "[$rk] $($p.Name) = $val"
                [void]$autorunAll.Add($line)
                if ($val -match '(?i)(powershell|wscript|cscript|mshta|cmd\.exe|\\Temp\\|\\Users\\Public\\|\.vbs|\.bat|\.js)') {
                    [void]$autorunSus.Add($line)
                }
            }
        } catch {}
    }

    $startupFolders = @(
        "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup",
        "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Startup"
    )
    foreach ($sf in $startupFolders) {
        if (-not (Test-Path -LiteralPath $sf)) { continue }
        Get-ChildItem -LiteralPath $sf -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' } | ForEach-Object {
            $target = if ($_.Extension -eq '.lnk') { Get-ShortcutTargetSafe -LnkPath $_.FullName } else { $_.FullName }
            $line = "[Папка Startup] $($_.Name) -> $target"
            [void]$autorunAll.Add($line)
            if (($_.Extension -in @('.vbs', '.bat', '.cmd', '.ps1', '.js', '.scr')) -or ($target -match '(?i)(\\Temp\\|\\Users\\Public\\|powershell|wscript|mshta)')) {
                [void]$autorunSus.Add($line)
            }
        }
    }

    if ($autorunSus.Count -gt 0) {
        $msg = "В автозагрузке (реестр или папка Startup) найдены скрипты или запуск из временных папок ($($autorunSus.Count) шт.) — проверь в отчёте!"
        & $raiseRat 1 $msg
        [void]$items.Add((New-DiagItem -Category 'Автозапуск' -Title 'Подозрительные записи автозагрузки' -Severity 'WARN' `
            -Summary $msg -Details ($autorunSus -join "`r`n") -ThreatArea 'RAT'))
    } else {
        [void]$items.Add((New-DiagItem -Category 'Автозапуск' -Title 'Автозагрузка (реестр и папки Startup)' -Severity 'OK' `
            -Summary "Найдено записей: $($autorunAll.Count). Скрытых скриптов и запусков из Temp в автозагрузке нет." `
            -Details ($autorunAll -join "`r`n") -ThreatArea 'RAT'))
    }
    [void]$rawSections.Add("=== АВТОЗАГРУЗКА (РЕЕСТР + STARTUP) ===`r`n$($autorunAll -join "`r`n")`r`n")

    # Сторонние работающие службы из AppData/Temp/Public
    $susServices = New-Object System.Collections.ArrayList
    try {
        $svcs = @(Get-CimInstance Win32_Service -Filter "State='Running'" -ErrorAction Stop)
        foreach ($sv in $svcs) {
            $pn = if ($sv.PathName) { [string]$sv.PathName } else { '' }
            if ($pn -match '(?i)(\\AppData\\|\\Temp\\|\\Users\\Public\\|powershell|cmd\.exe|wscript|mshta)') {
                [void]$susServices.Add("Служба «$($sv.Name)» ($($sv.DisplayName)) -> $pn")
            }
        }
        if ($susServices.Count -gt 0) {
            $msg = "Найдены работающие службы Windows, запущенные из необычных папок (AppData/Temp/скрипты): $($susServices.Count) шт."
            & $raiseMiner 2 $msg
            & $raiseRat   2 $msg
            [void]$items.Add((New-DiagItem -Category 'Автозапуск' -Title 'Подозрительные службы Windows' -Severity 'ALERT' `
                -Summary $msg -Details ($susServices -join "`r`n") -ThreatArea 'MINER'))
        } else {
            [void]$items.Add((New-DiagItem -Category 'Автозапуск' -Title 'Службы Windows' -Severity 'OK' `
                -Summary 'Работающих служб из AppData/Temp или через скрытые скрипты не обнаружено.' `
                -Details 'Все запущенные службы расположены в штатных каталогах.' -ThreatArea 'MINER'))
        }
        if ($susServices.Count -gt 0) { [void]$rawSections.Add("=== ПОДОЗРИТЕЛЬНЫЕ СЛУЖБЫ ===`r`n$($susServices -join "`r`n")`r`n") }
    } catch {}

    # =========================================================================
    # 7. БЫСТРЫЙ ОСМОТР СКРЫТЫХ ИСПОЛНЯЕМЫХ ФАЙЛОВ В ГОРЯЧИХ ПАПКАХ РАТНИКОВ
    # =========================================================================
    if ($OnProgress) { & $OnProgress 'Проверка скрытых .exe/.vbs файлов в AppData и Public...' }

    $hiddenExes = New-Object System.Collections.ArrayList
    $hotDirs = @("$env:APPDATA", "$env:PUBLIC")
    foreach ($hd in $hotDirs) {
        if (-not (Test-Path -LiteralPath $hd)) { continue }
        Get-ChildItem -LiteralPath $hd -File -Force -ErrorAction SilentlyContinue | Where-Object {
            $_.Extension -in @('.exe', '.vbs', '.bat', '.scr', '.js', '.ps1')
        } | ForEach-Object {
            $isHidden = (($_.Attributes -band [System.IO.FileAttributes]::Hidden) -ne 0)
            $sig = if ($_.Extension -eq '.exe') { & $getSigCached $_.FullName } else { 'Скрипт (без подписи)' }
            if ($isHidden -or ($sig -like 'НЕ подписан*') -or ($_.Extension -ne '.exe')) {
                $tag = if ($isHidden) { '[СКРЫТЫЙ] ' } else { '' }
                [void]$hiddenExes.Add("$tag$($_.FullName) | $sig | Изменён: $($_.LastWriteTime.ToString('dd.MM.yyyy HH:mm'))")
            }
        }
    }

    if ($hiddenExes.Count -gt 0) {
        $hasHiddenAttr = @($hiddenExes | Where-Object { $_ -like '[СКРЫТЫЙ]*' }).Count -gt 0
        if ($hasHiddenAttr) {
            $msg = "В корне AppData или Public лежат СКРЫТЫЕ исполняемые файлы ($($hiddenExes.Count) шт.) — ратники и стиллеры часто прячутся именно там!"
            & $raiseRat 2 $msg
            [void]$items.Add((New-DiagItem -Category 'Подозрительные файлы' -Title 'Скрытые файлы в AppData / Public!' -Severity 'ALERT' `
                -Summary $msg -Details ($hiddenExes -join "`r`n") -ThreatArea 'RAT'))
        } else {
            $msg = "В корне AppData / Public найдены неподписанные .exe или скрипты ($($hiddenExes.Count) шт.) — посмотри список в отчёте."
            & $raiseOther 1 $msg
            [void]$items.Add((New-DiagItem -Category 'Подозрительные файлы' -Title 'Неподписанные файлы в AppData / Public' -Severity 'WARN' `
                -Summary $msg -Details ($hiddenExes -join "`r`n") -ThreatArea 'OTHER'))
        }
        [void]$rawSections.Add("=== ПОДОЗРИТЕЛЬНЫЕ ФАЙЛЫ В КОРНЕ APPDATA / PUBLIC ===`r`n$($hiddenExes -join "`r`n")`r`n")
    } else {
        [void]$items.Add((New-DiagItem -Category 'Подозрительные файлы' -Title 'Горячие папки (AppData / Public)' -Severity 'OK' `
            -Summary 'Скрытых и посторонних исполняемых файлов в корне AppData и Public не найдено.' `
            -Details 'Чисто.' -ThreatArea 'RAT'))
    }

    return [PSCustomObject]@{
        Items        = $items
        RawSections  = $rawSections
        RatLevel     = $levels.Rat
        RatReasons   = $ratReasons
        MinerLevel   = $levels.Miner
        MinerReasons = $minerReasons
        OtherLevel   = $levels.Other
        OtherReasons = $otherReasons
    }
}

function Invoke-HardwareDiagnostics {
    param([scriptblock]$OnProgress)

    $items       = New-Object System.Collections.ArrayList
    $rawSections = New-Object System.Collections.ArrayList
    $fpsReasons  = New-Object System.Collections.ArrayList
    $hwLines     = New-Object System.Text.StringBuilder

    if ($OnProgress) { & $OnProgress 'Проверка процессора, памяти, видеокарты и дисков под Majestic RP...' }

    # 1. Процессор и схема электропитания
    try {
        $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
        $powerText = (powercfg /getactivescheme 2>$null) -join ' '
        $isHighPerf = ($powerText -match '(?i)(8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c|e9a42b02-d5df-448d-aa00-03f14749eb61|высокая|ultimate|максимальная|high performance)')
        [void]$hwLines.AppendLine("Процессор: $($cpu.Name) ($($cpu.NumberOfCores) ядер / $($cpu.NumberOfLogicalProcessors) потоков, база $($cpu.MaxClockSpeed) МГц)")
        [void]$hwLines.AppendLine("Схема электропитания: $powerText")

        if (-not $isHighPerf) {
            [void]$fpsReasons.Add('Стоит не «Высокая производительность» — процессор сбрасывает частоту в игре (исправится кнопкой настройки FPS).')
            [void]$items.Add((New-DiagItem -Category 'Железо и FPS' -Title 'Процессор и схема питания' -Severity 'WARN' `
                -Summary "$($cpu.Name). Сейчас НЕ «Высокая производительность» — из-за этого возможны просадки FPS." `
                -Details "Активная схема: $powerText" -ThreatArea 'FPS'))
        } else {
            [void]$items.Add((New-DiagItem -Category 'Железо и FPS' -Title 'Процессор и схема питания' -Severity 'OK' `
                -Summary "$($cpu.Name). Включена производительная схема питания." `
                -Details "Активная схема: $powerText" -ThreatArea 'FPS'))
        }
    } catch {}

    # 2. Оперативная память (одноканал / двухканал + занятость)
    try {
        $sticks = @(Get-CimInstance Win32_PhysicalMemory -ErrorAction Stop)
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        $totalRamGb = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
        $freeRamGb  = [math]::Round($os.FreePhysicalMemory / 1MB, 1)
        $usedRamGb  = [math]::Round($totalRamGb - $freeRamGb, 1)
        $stickInfo = ($sticks | ForEach-Object {
            "Слот $($_.DeviceLocator): $([math]::Round($_.Capacity / 1GB, 0)) ГБ ($($_.Speed) МГц)"
        }) -join "`r`n"

        [void]$hwLines.AppendLine("ОЗУ: $totalRamGb ГБ (занято сейчас: $usedRamGb ГБ), планок: $($sticks.Count)")
        [void]$hwLines.AppendLine($stickInfo)

        if ($sticks.Count -eq 1) {
            [void]$fpsReasons.Add("Оперативная память работает в ОДНОКАНАЛЬНОМ режиме (всего 1 планка $totalRamGb ГБ) — для GTA V / Majestic RP это сильный тормоз!")
            [void]$items.Add((New-DiagItem -Category 'Железо и FPS' -Title 'Оперативная память (ОЗУ)' -Severity 'WARN' `
                -Summary "Стоит всего 1 планка ($totalRamGb ГБ) — одноканальный режим сильно режет стабильность FPS в GTA V!" `
                -Details "Занято: $usedRamGb из $totalRamGb ГБ.`r`n$stickInfo" -ThreatArea 'FPS'))
        } elseif ($usedRamGb -gt ($totalRamGb * 0.65)) {
            [void]$fpsReasons.Add("Сейчас занято $usedRamGb из $totalRamGb ГБ памяти — перед игрой нужно закрывать лишние программы.")
            [void]$items.Add((New-DiagItem -Category 'Железо и FPS' -Title 'Оперативная память (ОЗУ)' -Severity 'WARN' `
                -Summary "Занято $usedRamGb из $totalRamGb ГБ — фоновые программы съедают много памяти." `
                -Details "Планок: $($sticks.Count)`r`n$stickInfo" -ThreatArea 'FPS'))
        } else {
            [void]$items.Add((New-DiagItem -Category 'Железо и FPS' -Title 'Оперативная память (ОЗУ)' -Severity 'OK' `
                -Summary "$totalRamGb ГБ ($($sticks.Count) планки), занято сейчас $usedRamGb ГБ." `
                -Details $stickInfo -ThreatArea 'FPS'))
        }
    } catch {}

    # 3. Видеокарта и дата драйвера
    try {
        $gpus = @(Get-CimInstance Win32_VideoController -ErrorAction Stop)
        $gpuLines = New-Object System.Collections.ArrayList
        $oldDriver = $false
        foreach ($g in $gpus) {
            $drvDateStr = 'неизвестно'
            if ($g.DriverDate) {
                $drvDate = [datetime]$g.DriverDate
                $drvDateStr = $drvDate.ToString('dd.MM.yyyy')
                if (((Get-Date) - $drvDate).TotalDays -gt 450) { $oldDriver = $true }
            }
            $line = "$($g.Name) | Драйвер: $($g.DriverVersion) от $drvDateStr"
            [void]$gpuLines.Add($line)
            [void]$hwLines.AppendLine("Видеокарта: $line")
        }
        if ($oldDriver) {
            [void]$fpsReasons.Add('Драйвер видеокарты старше года — желательно обновить его с официального сайта AMD/NVIDIA.')
            [void]$items.Add((New-DiagItem -Category 'Железо и FPS' -Title 'Видеокарта и драйвер' -Severity 'WARN' `
                -Summary "Драйвер видеокарты устарел (старше года) — стоит обновить." `
                -Details ($gpuLines -join "`r`n") -ThreatArea 'FPS'))
        } else {
            [void]$items.Add((New-DiagItem -Category 'Железо и FPS' -Title 'Видеокарта и драйвер' -Severity 'OK' `
                -Summary ($gpuLines -join ' | ') `
                -Details ($gpuLines -join "`r`n") -ThreatArea 'FPS'))
        }
    } catch {}

    # 4. Свободное место на SSD
    try {
        $disks = @(Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" -ErrorAction Stop)
        $diskLines = New-Object System.Collections.ArrayList
        $lowDisk = $false
        foreach ($d in $disks) {
            if (-not $d.Size -or $d.Size -le 0) { continue }
            $totalGb = [math]::Round($d.Size / 1GB, 1)
            $freeGb  = [math]::Round($d.FreeSpace / 1GB, 1)
            $freePct = [math]::Round(($d.FreeSpace / $d.Size) * 100, 0)
            $flag = ''
            if ($freePct -lt 15 -or $freeGb -lt 20) {
                $lowDisk = $true
                $flag = ' [МАЛО МЕСТА!]'
            }
            $line = "Диск $($d.DeviceID) свободно $freeGb ГБ из $totalGb ГБ ($freePct%)$flag"
            [void]$diskLines.Add($line)
            [void]$hwLines.AppendLine($line)
        }
        if ($lowDisk) {
            [void]$fpsReasons.Add('На одном из дисков SSD мало свободного места (<15% или <20 ГБ) — из-за этого игра фризит.')
            [void]$items.Add((New-DiagItem -Category 'Железо и FPS' -Title 'Свободное место на SSD' -Severity 'WARN' `
                -Summary 'На одном из дисков меньше 15% (или 20 ГБ) свободного места — SSD замедляется и появляются фризы!' `
                -Details ($diskLines -join "`r`n") -ThreatArea 'FPS'))
        } else {
            [void]$items.Add((New-DiagItem -Category 'Железо и FPS' -Title 'Свободное место на SSD' -Severity 'OK' `
                -Summary ($diskLines -join ' | ') `
                -Details ($diskLines -join "`r`n") -ThreatArea 'FPS'))
        }
    } catch {}

    # 5. Игровой режим и Xbox GameDVR
    try {
        $gameMode = $null
        $gameDvr = $null
        if (Test-Path 'HKCU:\Software\Microsoft\GameBar') {
            $gb = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\GameBar' -ErrorAction SilentlyContinue
            if ($gb.PSObject.Properties.Name -contains 'AutoGameModeEnabled') { $gameMode = $gb.AutoGameModeEnabled }
        }
        if (Test-Path 'HKCU:\System\GameConfigStore') {
            $gcs = Get-ItemProperty -Path 'HKCU:\System\GameConfigStore' -ErrorAction SilentlyContinue
            if ($gcs.PSObject.Properties.Name -contains 'GameDVR_Enabled') { $gameDvr = $gcs.GameDVR_Enabled }
        }
        $dvrInfo = "Игровой режим: $(if ($gameMode -eq 0) { 'Выключен' } else { 'Включён' }); Фоновая запись GameDVR: $(if ($gameDvr -eq 0) { 'Выключена' } else { 'Включена (ест FPS!)' })"
        [void]$hwLines.AppendLine($dvrInfo)

        if ($gameDvr -ne 0 -or $gameMode -eq 0) {
            [void]$fpsReasons.Add('Включена фоновая запись экрана Xbox GameDVR (или выключен Игровой режим) — отключаем это для прироста FPS.')
            [void]$items.Add((New-DiagItem -Category 'Железо и FPS' -Title 'Игровые настройки Windows' -Severity 'WARN' `
                -Summary 'Фоновая запись экрана Xbox GameDVR мешает игре (кнопка «1 клик» это исправляет).' `
                -Details $dvrInfo -ThreatArea 'FPS'))
        } else {
            [void]$items.Add((New-DiagItem -Category 'Железо и FPS' -Title 'Игровые настройки Windows' -Severity 'OK' `
                -Summary 'Игровой режим включён, фоновая запись экрана отключена.' `
                -Details $dvrInfo -ThreatArea 'FPS'))
        }
    } catch {}

    [void]$rawSections.Add("=== ЖЕЛЕЗО И НАСТРОЙКИ FPS ===`r`n$($hwLines.ToString())")

    return [PSCustomObject]@{
        Items       = $items
        RawSections = $rawSections
        FpsReasons  = $fpsReasons
    }
}

function Build-HumanVerdicts {
    param($SecResult, $HwResult)

    # 1. Вердикт по РАТНИКУ (RAT)
    $ratStatus = 'ЧИСТО'
    $ratColor  = '#22C55E'
    $ratText   = 'Признаков ратника (программы скрытой слежки и удалённого управления) не найдено: системные процессы подлинные, скрытых подключений без подписи нет, Winlogon и WMI чистые.'
    if ($SecResult.RatLevel -eq 2) {
        $ratStatus = 'ВЫСОКИЙ РИСК РАТНИКА!'
        $ratColor  = '#EF4444'
        $ratText   = "Обнаружены сильные признаки ратника или трояна:`r`n• " + (($SecResult.RatReasons | Select-Object -Unique) -join "`r`n• ")
    } elseif ($SecResult.RatLevel -eq 1) {
        $ratStatus = 'ЕСТЬ ПОДОЗРИТЕЛЬНЫЕ МОМЕНТЫ'
        $ratColor  = '#F59E0B'
        $ratText   = "Явного ратника не видно, но есть вещи, которые стоит проверить вручную:`r`n• " + (($SecResult.RatReasons | Select-Object -Unique) -join "`r`n• ")
    }

    # 2. Вердикт по МАЙНЕРУ
    $minerStatus = 'ЧИСТО'
    $minerColor  = '#22C55E'
    $minerText   = 'Признаков скрытого майнера не найдено: процессор и видеокарта в простое не перегружены, Диспетчер задач не перехвачен, файл hosts и WMI-подписки чистые.'
    if ($SecResult.MinerLevel -eq 2) {
        $minerStatus = 'ВЫСОКИЙ РИСК МАЙНЕРА!'
        $minerColor  = '#EF4444'
        $minerText   = "Обнаружены сильные признаки скрытого майнера:`r`n• " + (($SecResult.MinerReasons | Select-Object -Unique) -join "`r`n• ")
    } elseif ($SecResult.MinerLevel -eq 1) {
        $minerStatus = 'ПОДОЗРИТЕЛЬНО (ПРОВЕРЬ)'
        $minerColor  = '#F59E0B'
        $minerText   = "Есть косвенные признаки, требующие внимания:`r`n• " + (($SecResult.MinerReasons | Select-Object -Unique) -join "`r`n• ")
    }

    # 3. Вердикт по ПРОЧИМ ПРОБЛЕМАМ И FPS
    $fpsStatus = 'В НОРМЕ'
    $fpsColor  = '#22C55E'
    $allOther  = @($SecResult.OtherReasons) + @($HwResult.FpsReasons)
    if ($allOther.Count -gt 0) {
        $fpsStatus = "НАЙДЕНО ЗАМЕЧАНИЙ: $($allOther.Count)"
        $fpsColor  = '#F59E0B'
        $fpsText   = "• " + (($allOther | Select-Object -Unique) -join "`r`n• ")
    } else {
        $fpsText   = 'Серьёзных тормозов по настройкам Windows и дискам не найдено.'
    }

    # Пошаговый совет «Что делать прямо сейчас»
    $actionAdvice = if ($SecResult.RatLevel -eq 2) {
        'СРОЧНО: 1) НЕ вводи пароли на этом ПК. 2) Отправь сохранённый отчёт другу. 3) Прогони бесплатный Dr.Web CureIt! (кнопка ниже). Если он подтвердит ратник — лучший на 100% способ это чистая переустановка Windows и смена паролей с телефона.'
    } elseif ($SecResult.MinerLevel -eq 2) {
        'СРОЧНО: 1) Отправь сохранённый отчёт другу. 2) Скачай и прогони официальный Dr.Web CureIt! и/или Kaspersky Virus Removal Tool (вкладка «Проверка на вирусы») — они удалят майнер целиком.'
    } elseif ($SecResult.RatLevel -eq 1 -or $SecResult.MinerLevel -eq 1) {
        'Скинь сохранённый отчёт другу (чтобы он глянул жёлтые пункты), и для 100% спокойствия прогони один раз бесплатный Dr.Web CureIt!.'
    } else {
        'Явной заразы не найдено! Перезагрузи ПК, чтобы настройки FPS заработали в полную силу. Для 100% уверенности против редких скрытых вирусов можно один раз прогнать Dr.Web CureIt!.'
    }

    return [PSCustomObject]@{
        RatLevel     = $SecResult.RatLevel
        RatStatus    = $ratStatus
        RatColor     = $ratColor
        RatText      = $ratText
        MinerLevel   = $SecResult.MinerLevel
        MinerStatus  = $minerStatus
        MinerColor   = $minerColor
        MinerText    = $minerText
        FpsStatus    = $fpsStatus
        FpsColor     = $fpsColor
        FpsText      = $fpsText
        ActionAdvice = $actionAdvice
    }
}

function Invoke-FullDiagnostics {
    param([scriptblock]$OnProgress)

    $sec = Invoke-SecurityDiagnostics -OnProgress $OnProgress
    $hw  = Invoke-HardwareDiagnostics -OnProgress $OnProgress
    $verdict = Build-HumanVerdicts -SecResult $sec -HwResult $hw

    $allItems = New-Object System.Collections.ArrayList
    foreach ($i in $sec.Items) { [void]$allItems.Add($i) }
    foreach ($i in $hw.Items)  { [void]$allItems.Add($i) }

    $alerts = @($allItems | Where-Object { $_.Severity -eq 'ALERT' }).Count
    $warns  = @($allItems | Where-Object { $_.Severity -eq 'WARN' }).Count
    $oks    = @($allItems | Where-Object { $_.Severity -eq 'OK' }).Count

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('=================================================================')
    [void]$sb.AppendLine("ДОСКОНАЛЬНЫЙ ОТЧЁТ ДИАГНОСТИКИ ПК — $(Get-Date -Format 'dd.MM.yyyy HH:mm:ss')")
    [void]$sb.AppendLine("Компьютер: $env:COMPUTERNAME | Пользователь: $env:USERNAME")
    [void]$sb.AppendLine("Итого проверок: $($allItems.Count) (ТРЕВОГА=$alerts | ВНИМАНИЕ=$warns | НОРМА=$oks)")
    [void]$sb.AppendLine('=================================================================')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('>>> ПОНЯТНЫЙ ВЕРДИКТ <<<')
    [void]$sb.AppendLine("1) РАТНИК (скрытая слежка/доступ): $($verdict.RatStatus)")
    [void]$sb.AppendLine($verdict.RatText)
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine("2) МАЙНЕР (скрытая добыча крипты): $($verdict.MinerStatus)")
    [void]$sb.AppendLine($verdict.MinerText)
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine("3) ПРОЧЕЕ И ЖЕЛЕЗО ПОД FPS: $($verdict.FpsStatus)")
    [void]$sb.AppendLine($verdict.FpsText)
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine("ЧТО ДЕЛАТЬ: $($verdict.ActionAdvice)")
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('--- ПОЛНЫЙ СПИСОК ПРОВЕРОК ---')
    foreach ($item in $allItems) {
        [void]$sb.AppendLine("[$($item.Severity)] [$($item.Category)] $($item.Title): $($item.Summary)")
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('--- ТЕХНИЧЕСКИЕ ПОДРОБНОСТИ (ДЛЯ РАЗБОРА) ---')
    foreach ($s in $sec.RawSections) { [void]$sb.AppendLine($s) }
    foreach ($s in $hw.RawSections)  { [void]$sb.AppendLine($s) }

    return [PSCustomObject]@{
        Timestamp  = Get-Date
        Items      = $allItems
        AlertCount = $alerts
        WarnCount  = $warns
        OkCount    = $oks
        Verdict    = $verdict
        ReportText = $sb.ToString()
    }
}
