#Requires -Version 5.1
# AutoGameMode.ps1 — Установщик/удалитель Авто-игрового + Тихого режима PC-Helper v6.
# Копирует программу в C:\PC-Helper, применяет постоянные безопасные ускорители
# (НЕ трогая settings.xml GTA V!) и ставит тихий автозапуск TrayGuard с правами администратора.

Set-StrictMode -Version Latest

$script:InstallDir = 'C:\PC-Helper'
$script:TaskName   = 'PC-Helper AutoGameMode'

function Get-AutoGameModeStatus {
    $task = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
    $guardRunning = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like '*TrayGuard.ps1*' }).Count -gt 0
    return [PSCustomObject]@{
        IsInstalled = ($null -ne $task) -and (Test-Path -LiteralPath (Join-Path $script:InstallDir 'app\TrayGuard.ps1'))
        IsRunning   = $guardRunning
        InstallDir  = $script:InstallDir
    }
}

function Stop-TrayGuardProcesses {
    try {
        Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.CommandLine -like '*TrayGuard.ps1*' } |
            ForEach-Object { Stop-Process -Id ([int]$_.ProcessId) -Force -ErrorAction SilentlyContinue }
    } catch {}
}

function Disable-DiscordHardwareAccelerationSafe {
    $cfgPath = Join-Path $env:APPDATA 'discord\settings.json'
    if (-not (Test-Path -LiteralPath $cfgPath -PathType Leaf)) {
        return '[Discord] Файл настроек Discord не найден (пропущено).'
    }
    try {
        $raw = Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8 -ErrorAction Stop
        $obj = $raw | ConvertFrom-Json -ErrorAction Stop
        if ($obj.PSObject.Properties.Name -contains 'enableHardwareAcceleration') {
            $obj.enableHardwareAcceleration = $false
        } else {
            $obj | Add-Member -MemberType NoteProperty -Name 'enableHardwareAcceleration' -Value $false
        }
        $outJson = $obj | ConvertTo-Json -Depth 10
        [System.IO.File]::WriteAllText($cfgPath, $outJson, [System.Text.UTF8Encoding]::new($false))
        return '[Discord] Аппаратное ускорение отключено в settings.json (перезапусти Discord, чтобы он перестал грузить RX 570).'
    } catch {
        return "[Discord] Не удалось обновить settings.json: $($_.Exception.Message)"
    }
}

function Install-AutoGameMode {
    param(
        [string]$SourceRootDir,
        [bool]$NightQuietDefault = $false,
        [scriptblock]$OnProgress
    )

    $log = New-Object System.Text.StringBuilder
    [void]$log.AppendLine('=== УСТАНОВКА АВТО-ИГРОВОГО + ТИХОГО РЕЖИМА PC-HELPER v7.0 ===')

    # 1. Точка восстановления
    if ($OnProgress) { & $OnProgress 'Шаг 1/6: Создаю точку восстановления Windows (страховка)...' }
    $rp = New-SafeRestorePoint -Description 'PC-Helper v7.0 Авто-режим'
    [void]$log.AppendLine("[Точка восстановления] $($rp.Message)")

    # 2. Постоянные безопасные ускорители Windows (НЕ трогаем settings.xml и НЕ трогаем схему питания — ей управляет TrayGuard!)
    if ($OnProgress) { & $OnProgress 'Шаг 2/6: Применяю постоянные ускорители (MPO AMD, MMCSS, ULPS, сеть, телеметрия)...' }
    $fpsLog = Invoke-FpsTweaks -Options @{
        CreateRestorePoint = $false
        CpuAndPower        = $false
        MmcssPriority      = $true
        GpuAmdBoost        = $true
        GameModeAndNoDvr   = $true
        SsdAndMemory       = $true
        VisualEffects      = $false
        NetworkGaming      = $true
        RawMouse           = $false
    } -OnProgress $OnProgress
    [void]$log.AppendLine($fpsLog.Trim())

    # 2б. Официальный MPO-фикс для видеокарт AMD RX 570 + TdrDelay=10 + отключение фоновой телеметрии DiagTrack/WerSvc
    try {
        Set-RegistryValueSafe -Path 'HKLM:\SOFTWARE\Microsoft\Windows\DWM' -Name 'OverlayTestMode' -Value 5 -Type DWord
        Set-RegistryValueSafe -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -Name 'TdrDelay' -Value 10 -Type DWord
        [void]$log.AppendLine('[AMD MPO + TdrDelay] Отключён MPO (OverlayTestMode=5 — официальный фикс статтеров/Alt+Tab для AMD RX 570) и выставлен TdrDelay=10.')
    } catch {
        [void]$log.AppendLine("[AMD MPO] Ошибка: $($_.Exception.Message)")
    }

    foreach ($tSvc in @('DiagTrack', 'WerSvc')) {
        try {
            $s = Get-Service -Name $tSvc -ErrorAction SilentlyContinue
            if ($s) {
                if ($s.Status -eq 'Running') { Stop-Service -Name $tSvc -Force -ErrorAction SilentlyContinue }
                Set-Service -Name $tSvc -StartupType Disabled -ErrorAction SilentlyContinue
            }
        } catch {}
    }
    [void]$log.AppendLine('[Телеметрия] Отключены фоновые службы DiagTrack и WerSvc (меньше случайных фризов CPU/SSD).')

    # 3. Фиксированный файл подкачки 16 ГБ на SSD (НЕ трогая settings.xml!)
    if ($OnProgress) { & $OnProgress 'Шаг 3/6: Настраиваю фиксированный файл подкачки 16 ГБ на SSD...' }
    $pf = Set-FixedPageFile16Gb
    [void]$log.AppendLine($pf.LogText.Trim())

    # 4. Отключаем аппаратное ускорение Discord + Комфорт Windows v7.0 + быстрая очистка мусора
    if ($OnProgress) { & $OnProgress 'Шаг 4/6: Настраиваю комфорт Windows v7 (без Bing/рекламы/залипания Shift/приглушения Discord) и чищу мусор...' }
    [void]$log.AppendLine((Disable-DiscordHardwareAccelerationSafe))
    if (Get-Command -Name 'Invoke-ComfortTweaks' -ErrorAction SilentlyContinue) {
        [void]$log.AppendLine((Invoke-ComfortTweaks))
    }
    $clean = Invoke-SafeCleanup -SelectedIds @('UserTemp', 'WinTemp', 'Shaders', 'DiscordCache', 'WerLogs') -OnProgress $OnProgress
    [void]$log.AppendLine("[Очистка] Освобождено $($clean.FreedText) (удалено файлов: $($clean.DeletedFiles)).")

    # 5. Копируем программу в постоянную папку C:\PC-Helper
    if ($OnProgress) { & $OnProgress 'Шаг 5/6: Устанавливаю PC-Helper в C:\PC-Helper и настраиваю тихий автозапуск...' }
    Stop-TrayGuardProcesses
    Start-Sleep -Milliseconds 400

    $destApp = Join-Path $script:InstallDir 'app'
    if (-not (Test-Path -LiteralPath $destApp)) {
        New-Item -Path $destApp -ItemType Directory -Force | Out-Null
    }
    $srcNormalized  = $SourceRootDir.TrimEnd('\').ToLowerInvariant()
    $destNormalized = $script:InstallDir.TrimEnd('\').ToLowerInvariant()
    if ($srcNormalized -ne $destNormalized) {
        Copy-Item -Path (Join-Path $SourceRootDir 'PC-Helper.bat') -Destination $script:InstallDir -Force -ErrorAction SilentlyContinue
        Copy-Item -Path (Join-Path $SourceRootDir 'README.txt') -Destination $script:InstallDir -Force -ErrorAction SilentlyContinue
        Copy-Item -Path (Join-Path $SourceRootDir 'version.json') -Destination $script:InstallDir -Force -ErrorAction SilentlyContinue
        Copy-Item -Path (Join-Path $SourceRootDir 'app\*') -Destination $destApp -Recurse -Force -ErrorAction Stop
    }

    # Сохраняем конфиг с профилями игр и настройками сторожа v7.2, бережно сохраняя пользовательские игры и ключ VT
    $cfgFile = Join-Path $script:InstallDir 'guard_config.json'
    $existingGames = $null
    $autoNightOn   = $true
    $dlGuardOn     = $true
    $vtKey         = ''
    if (Test-Path -LiteralPath $cfgFile) {
        try {
            $old = Get-Content -LiteralPath $cfgFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($old -and ($old.PSObject.Properties.Name -contains 'Games') -and $old.Games) {
                $existingGames = @($old.Games)
            }
            if ($old -and ($old.PSObject.Properties.Name -contains 'AutoNightSchedule')) {
                $autoNightOn = [bool]$old.AutoNightSchedule
            }
            if ($old -and ($old.PSObject.Properties.Name -contains 'DownloadGuardEnabled')) {
                $dlGuardOn = [bool]$old.DownloadGuardEnabled
            }
            if ($old -and ($old.PSObject.Properties.Name -contains 'VirusTotalApiKey') -and $old.VirusTotalApiKey) {
                $vtKey = [string]$old.VirusTotalApiKey
            }
        } catch {}
    }
    if (-not $existingGames) {
        $existingGames = @(
            @{ Id = 'Majestic'; Name = 'GTA V / Majestic RP';       Processes = @('GTA5', 'GTA5_Enhanced', 'ragemp_v', 'altv'); Profile = 'Max' },
            @{ Id = 'DL2';      Name = 'Dying Light 2: Stay Human'; Processes = @('DyingLightGame_x64_rwdi', 'DyingLightGame'); Profile = 'Max' },
            @{ Id = 'DBD';      Name = 'Dead by Daylight';          Processes = @('DeadByDaylight-Win64-Shipping', 'DeadByDaylight-EGS-Shipping', 'DeadByDaylight-WinGDK-Shipping', 'DeadByDaylight'); Profile = 'Quiet' },
            @{ Id = 'Roblox';   Name = 'Roblox';                    Processes = @('RobloxPlayerBeta'); Profile = 'Light' }
        )
    }
    $cfgJson = (@{
        NightQuietMode       = $NightQuietDefault
        AutoNightSchedule    = $autoNightOn
        DownloadGuardEnabled = $dlGuardOn
        VirusTotalApiKey     = $vtKey
        Games                = $existingGames
    } | ConvertTo-Json -Depth 6)
    [System.IO.File]::WriteAllText($cfgFile, $cfgJson, [System.Text.UTF8Encoding]::new($false))

    # 6. Регистрируем задачу Планировщика с правами Highest (тихий автостарт без UAC и без окон!)
    $trayScript = Join-Path $destApp 'TrayGuard.ps1'
    try {
        $action    = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File `"$trayScript`""
        $trigger   = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
        $principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Highest
        $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)

        Register-ScheduledTask -TaskName $script:TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force -ErrorAction Stop | Out-Null
        [void]$log.AppendLine("[Автозапуск] Задача «$($script:TaskName)» создана (тихий старт при входе в Windows без окон и UAC).")
    } catch {
        [void]$log.AppendLine("[Автозапуск] Ошибка создания задачи: $($_.Exception.Message)")
    }

    # Запускаем TrayGuard прямо сейчас!
    if ($OnProgress) { & $OnProgress 'Шаг 6/6: Запускаю тихого агента в трее возле часов...' }
    try {
        Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-STA', '-File', "`"$trayScript`"")
        [void]$log.AppendLine('[Трей-агент] Запущен! Ищи маленькую иконку молнии возле часов в правом нижнем углу.')
    } catch {
        [void]$log.AppendLine("[Трей-агент] Ошибка запуска: $($_.Exception.Message)")
    }

    [void]$log.AppendLine('')
    [void]$log.AppendLine('ГОТОВО! settings.xml НЕ трогался. Перезагрузи ПК 1 раз (чтобы вступили в силу MPO-фикс, TdrDelay и файл подкачки 16 ГБ) — дальше всё будет работать САМО!')
    return $log.ToString()
}

function Uninstall-AutoGameMode {
    param([scriptblock]$OnProgress)

    $log = New-Object System.Text.StringBuilder
    if ($OnProgress) { & $OnProgress 'Удаляю авто-режим и возвращаю стандартные настройки Windows...' }

    Stop-TrayGuardProcesses
    try {
        Unregister-ScheduledTask -TaskName $script:TaskName -Confirm:$false -ErrorAction SilentlyContinue
        [void]$log.AppendLine("[Автозапуск] Задача «$($script:TaskName)» удалена.")
    } catch {}

    # Возвращаем MPO, телеметрию, файл подкачки, таймеры сна и все твики
    try {
        Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\DWM' -Name 'OverlayTestMode' -ErrorAction SilentlyContinue
        foreach ($tSvc in @('DiagTrack', 'WerSvc')) {
            if (Get-Service -Name $tSvc -ErrorAction SilentlyContinue) {
                Set-Service -Name $tSvc -StartupType Manual -ErrorAction SilentlyContinue
            }
        }
        [void]$log.AppendLine('[AMD MPO + Телеметрия] Стандартные значения Windows возвращены.')
    } catch {}

    [void]$log.AppendLine((Disable-AntiCrashIdleFix))
    [void]$log.AppendLine((Restore-DefaultPageFile))
    if (Get-Command -Name 'Restore-ComfortTweaks' -ErrorAction SilentlyContinue) {
        [void]$log.AppendLine((Restore-ComfortTweaks))
    }
    [void]$log.AppendLine((Restore-DefaultWindowsSettings -OnProgress $OnProgress))

    [void]$log.AppendLine('Авто-режим полностью удалён. Перезагрузи ПК для полного отката.')
    return $log.ToString()
}
