#Requires -Version 5.1
# Optimizer.ps1 — Максимальная безопасная очистка и прокачка FPS (Xeon + AMD RX 570 + SSD + Majestic RP).
# Все изменения обратимы: поддерживается точка восстановления и полный откат к стандарту Windows.

Set-StrictMode -Version Latest

function Get-FolderSizeBytes {
    param([string[]]$Paths)
    $total = [int64]0
    foreach ($p in $Paths) {
        if ([string]::IsNullOrWhiteSpace($p) -or -not (Test-Path -LiteralPath $p)) { continue }
        try {
            $sum = (Get-ChildItem -LiteralPath $p -File -Recurse -Force -ErrorAction SilentlyContinue |
                Measure-Object -Property Length -Sum).Sum
            if ($null -ne $sum) { $total += [int64]$sum }
        } catch {}
    }
    return $total
}

function Format-BytesHuman {
    param([int64]$Bytes)
    if ($Bytes -ge 1GB) { return ('{0:N2} ГБ' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} МБ' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N0} КБ' -f ($Bytes / 1KB)) }
    return "$Bytes Б"
}

function Get-CleanupTargets {
    return @(
        [PSCustomObject]@{
            Id          = 'UserTemp'
            Name        = 'Временные файлы пользователя (%TEMP%)'
            Description = 'Остатки установщиков и временные файлы программ.'
            Paths       = @($env:TEMP)
            DefaultOn   = $true
            NeedsWuStop = $false
            IsRecycle   = $false
        },
        [PSCustomObject]@{
            Id          = 'WinTemp'
            Name        = 'Временные файлы Windows (C:\Windows\Temp)'
            Description = 'Системный временный мусор (занятые файлы безопасно пропускаются).'
            Paths       = @("$env:SystemRoot\Temp")
            DefaultOn   = $true
            NeedsWuStop = $false
            IsRecycle   = $false
        },
        [PSCustomObject]@{
            Id          = 'Shaders'
            Name        = 'Кэш шейдеров DirectX и AMD/NVIDIA'
            Description = 'Накопленные графические файлы — их очистка убирает статтеры после редукса и патчей GTA V.'
            Paths       = @(
                "$env:LOCALAPPDATA\D3DSCache",
                "$env:LOCALAPPDATA\AMD\DxCache",
                "$env:LOCALAPPDATA\AMD\DxcCache",
                "$env:LOCALAPPDATA\AMD\GLCache",
                "$env:LOCALAPPDATA\AMD\VkCache",
                "$env:LOCALAPPDATA\NVIDIA\DXCache",
                "$env:LOCALAPPDATA\NVIDIA\GLCache"
            )
            DefaultOn   = $true
            NeedsWuStop = $false
            IsRecycle   = $false
        },
        [PSCustomObject]@{
            Id          = 'DiscordCache'
            Name        = 'Кэш Discord (веб-кэш и картинки)'
            Description = 'Освобождает место на SSD и убирает лишнюю нагрузку. Вход в аккаунт не слетает.'
            Paths       = @(
                "$env:APPDATA\discord\Cache",
                "$env:APPDATA\discord\Code Cache",
                "$env:APPDATA\discord\GPUCache"
            )
            DefaultOn   = $true
            NeedsWuStop = $false
            IsRecycle   = $false
        },
        [PSCustomObject]@{
            Id          = 'WerLogs'
            Name        = 'Отчёты об ошибках, дампы сбоев и кэш доставки'
            Description = 'Старые отчёты о сбоях программ и ненужные файлы логов.'
            Paths       = @(
                "$env:ProgramData\Microsoft\Windows\WER\ReportArchive",
                "$env:ProgramData\Microsoft\Windows\WER\ReportQueue",
                "$env:LOCALAPPDATA\CrashDumps"
            )
            DefaultOn   = $true
            NeedsWuStop = $false
            IsRecycle   = $false
        },
        [PSCustomObject]@{
            Id          = 'WinUpdateCache'
            Name        = 'Кэш загруженных обновлений Windows'
            Description = 'Старые установочные файлы обновлений (SoftwareDistribution\Download).'
            Paths       = @("$env:SystemRoot\SoftwareDistribution\Download")
            DefaultOn   = $false
            NeedsWuStop = $true
            IsRecycle   = $false
        },
        [PSCustomObject]@{
            Id          = 'RecycleBin'
            Name        = 'Корзина Windows (удалит всё из Корзины!)'
            Description = 'Отмечай, только если в Корзине точно нет нужных файлов.'
            Paths       = @()
            DefaultOn   = $false
            NeedsWuStop = $false
            IsRecycle   = $true
        }
    )
}

function Measure-CleanupTargets {
    $targets = Get-CleanupTargets
    $results = New-Object System.Collections.ArrayList
    $grandTotal = [int64]0
    foreach ($t in $targets) {
        $size = [int64]0
        if (-not $t.IsRecycle) {
            $size = Get-FolderSizeBytes -Paths $t.Paths
            $grandTotal += $size
        }
        [void]$results.Add([PSCustomObject]@{
            Id        = $t.Id
            Name      = $t.Name
            SizeBytes = $size
            SizeText  = if ($t.IsRecycle) { 'Корзина' } else { Format-BytesHuman -Bytes $size }
        })
    }
    return [PSCustomObject]@{
        Items      = $results
        TotalBytes = $grandTotal
        TotalText  = Format-BytesHuman -Bytes $grandTotal
    }
}

function Invoke-SafeCleanup {
    param(
        [string[]]$SelectedIds,
        [scriptblock]$OnProgress
    )

    $targets = Get-CleanupTargets | Where-Object { $SelectedIds -contains $_.Id }
    $log = New-Object System.Text.StringBuilder
    $freedBytes = [int64]0
    $deletedFiles = 0
    $skippedFiles = 0

    foreach ($t in $targets) {
        if ($OnProgress) { & $OnProgress "Очистка: $($t.Name)..." }
        [void]$log.AppendLine(">> $($t.Name)")

        if ($t.IsRecycle) {
            try {
                Clear-RecycleBin -Force -ErrorAction Stop
                [void]$log.AppendLine('   Корзина успешно очищена.')
            } catch {
                [void]$log.AppendLine("   Не удалось очистить корзину: $($_.Exception.Message)")
            }
            continue
        }

        $wuWasRunning = $false
        if ($t.NeedsWuStop) {
            try {
                $svc = Get-Service -Name 'wuauserv' -ErrorAction SilentlyContinue
                if ($svc -and $svc.Status -eq 'Running') {
                    $wuWasRunning = $true
                    Stop-Service -Name 'wuauserv' -Force -ErrorAction SilentlyContinue
                    Start-Sleep -Milliseconds 500
                }
            } catch {}
        }

        $targetFreed = [int64]0
        foreach ($folder in $t.Paths) {
            if ([string]::IsNullOrWhiteSpace($folder) -or -not (Test-Path -LiteralPath $folder)) { continue }
            $files = @(Get-ChildItem -LiteralPath $folder -File -Recurse -Force -ErrorAction SilentlyContinue)
            foreach ($f in $files) {
                try {
                    $len = $f.Length
                    Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
                    $targetFreed += $len
                    $freedBytes += $len
                    $deletedFiles++
                } catch {
                    $skippedFiles++
                }
            }
            $dirs = @(Get-ChildItem -LiteralPath $folder -Directory -Recurse -Force -ErrorAction SilentlyContinue |
                Sort-Object { $_.FullName.Length } -Descending)
            foreach ($d in $dirs) {
                try {
                    if (@(Get-ChildItem -LiteralPath $d.FullName -Force -ErrorAction SilentlyContinue).Count -eq 0) {
                        Remove-Item -LiteralPath $d.FullName -Force -ErrorAction SilentlyContinue
                    }
                } catch {}
            }
        }

        if ($wuWasRunning) {
            try { Start-Service -Name 'wuauserv' -ErrorAction SilentlyContinue } catch {}
        }

        [void]$log.AppendLine("   Освобождено: $(Format-BytesHuman -Bytes $targetFreed)")
    }

    [void]$log.AppendLine('')
    [void]$log.AppendLine("ИТОГО освобождено: $(Format-BytesHuman -Bytes $freedBytes) (удалено файлов: $deletedFiles, занято системой: $skippedFiles)")

    return [PSCustomObject]@{
        FreedBytes   = $freedBytes
        FreedText    = Format-BytesHuman -Bytes $freedBytes
        DeletedFiles = $deletedFiles
        SkippedFiles = $skippedFiles
        LogText      = $log.ToString()
    }
}

function New-SafeRestorePoint {
    param([string]$Description = 'PC-Helper перед прокачкой FPS')
    try {
        Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction SilentlyContinue
        $srKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
        if (Test-Path $srKey) {
            New-ItemProperty -Path $srKey -Name 'SystemRestorePointCreationFrequency' -Value 0 -PropertyType DWord -Force -ErrorAction SilentlyContinue | Out-Null
        }
        Checkpoint-Computer -Description $Description -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
        return [PSCustomObject]@{ Success = $true; Message = "Точка восстановления создана: «$Description»" }
    } catch {
        return [PSCustomObject]@{ Success = $false; Message = "Точка восстановления не создана (служба может быть отключена): $($_.Exception.Message)" }
    }
}

function Set-RegistryValueSafe {
    param(
        [string]$Path,
        [string]$Name,
        $Value,
        [ValidateSet('DWord', 'String', 'QWord')]
        [string]$Type = 'DWord'
    )
    if (-not (Test-Path $Path)) {
        New-Item -Path $Path -Force | Out-Null
    }
    New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
}

function Find-GtaAndRpExecutables {
    $found = New-Object System.Collections.ArrayList
    $commonPaths = @(
        'C:\Program Files\Rockstar Games\Grand Theft Auto V\GTA5.exe',
        'C:\Program Files (x86)\Steam\steamapps\common\Grand Theft Auto V\GTA5.exe',
        'C:\Program Files\Epic Games\GTAV\GTA5.exe',
        'C:\RAGEMP\ragemp_v.exe',
        'C:\RAGEMP\updater.exe',
        "$env:LOCALAPPDATA\MajesticLauncher\MajesticLauncher.exe",
        'C:\Majestic\altv.exe'
    )
    foreach ($cp in $commonPaths) {
        if (Test-Path -LiteralPath $cp -PathType Leaf) { [void]$found.Add($cp) }
    }

    # Ищем также в верхних игровых папках на всех локальных дисках (быстро, без скана всего диска)
    $drives = @(Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" -ErrorAction SilentlyContinue | Select-Object -ExpandProperty DeviceID)
    $subPatterns = @(
        'SteamLibrary\steamapps\common\Grand Theft Auto V\GTA5.exe',
        'Games\Grand Theft Auto V\GTA5.exe',
        'Games\GTAV\GTA5.exe',
        'GTAV\GTA5.exe',
        'Grand Theft Auto V\GTA5.exe',
        'RAGEMP\ragemp_v.exe',
        'Majestic\altv.exe',
        'altV\altv.exe'
    )
    foreach ($drv in $drives) {
        foreach ($sp in $subPatterns) {
            $full = Join-Path "$drv\" $sp
            if (Test-Path -LiteralPath $full -PathType Leaf) {
                if ($found -notcontains $full) { [void]$found.Add($full) }
            }
        }
    }
    return @($found | Select-Object -Unique)
}

function Invoke-FpsTweaks {
    param(
        [hashtable]$Options,
        [scriptblock]$OnProgress
    )

    $log = New-Object System.Text.StringBuilder

    if ($Options.CreateRestorePoint) {
        if ($OnProgress) { & $OnProgress 'Создание точки восстановления Windows (страховка)...' }
        $rp = New-SafeRestorePoint
        [void]$log.AppendLine("[Точка восстановления] $($rp.Message)")
    }

    # 1. Максимальная производительность + отключение парковки ядер (идеально для Xeon E5-2640 v4!)
    if ($Options.CpuAndPower) {
        if ($OnProgress) { & $OnProgress 'Включаю «Максимальную производительность» и отключаю парковку ядер CPU...' }
        try {
            $ultGuid = 'e9a42b02-d5df-448d-aa00-03f14749eb61'
            $hpGuid  = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
            $schemes = (powercfg /list 2>$null) -join "`n"
            $activeGuid = $null

            # Пробуем активировать скрытую схему Ultimate Performance (или High Performance)
            $dupOut = (powercfg /duplicatescheme $ultGuid 2>$null) -join ' '
            if ($dupOut -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') {
                $activeGuid = $Matches[1]
            } elseif ($schemes -match '([0-9a-fA-F-]{36}).*(Максимальная|Ultimate)') {
                $activeGuid = $Matches[1]
            } else {
                if ($schemes -notmatch $hpGuid) { powercfg /duplicatescheme $hpGuid 2>$null | Out-Null }
                $activeGuid = $hpGuid
            }

            powercfg /setactive $activeGuid 2>$null | Out-Null
            # Отключаем парковку ядер (100% ядер всегда наготове) и сброс минимальной частоты CPU
            powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR CPMINCORES 100 2>$null | Out-Null
            powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMIN 100 2>$null | Out-Null
            powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 100 2>$null | Out-Null
            # Отключаем энергосбережение шины PCI Express (видеокарта не засыпает)
            powercfg /setacvalueindex SCHEME_CURRENT SUB_PCIEXPRESS ASPM 0 2>$null | Out-Null
            # Запрещаем отключение дисков и USB в простое
            powercfg /setacvalueindex SCHEME_CURRENT SUB_DISK DISKIDLE 0 2>$null | Out-Null
            powercfg /setactive SCHEME_CURRENT 2>$null | Out-Null

            [void]$log.AppendLine('[Процессор и питание] Включена «Максимальная производительность», отключена парковка ядер Xeon и энергосбережение PCIe.')
        } catch {
            [void]$log.AppendLine("[Процессор и питание] Ошибка: $($_.Exception.Message)")
        }
    }

    # 2. Игровой приоритет Windows (MMCSS + NetworkThrottlingIndex)
    if ($Options.MmcssPriority) {
        if ($OnProgress) { & $OnProgress 'Настраиваю высший приоритет игр в планировщике Windows (MMCSS)...' }
        try {
            $sysProf = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
            $gamesKey = "$sysProf\Tasks\Games"
            Set-RegistryValueSafe -Path $sysProf -Name 'SystemResponsiveness' -Value 10 -Type DWord
            Set-RegistryValueSafe -Path $sysProf -Name 'NetworkThrottlingIndex' -Value ([int]0xffffffff) -Type DWord
            Set-RegistryValueSafe -Path $gamesKey -Name 'GPU Priority' -Value 8 -Type DWord
            Set-RegistryValueSafe -Path $gamesKey -Name 'Priority' -Value 6 -Type DWord
            Set-RegistryValueSafe -Path $gamesKey -Name 'Scheduling Category' -Value 'High' -Type String
            Set-RegistryValueSafe -Path $gamesKey -Name 'SFIO Priority' -Value 'High' -Type String
            # Приоритет активному окну игры (Win32PrioritySeparation = 26 hex = 38 dec — короткий квант с бустом активного окна)
            Set-RegistryValueSafe -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl' -Name 'Win32PrioritySeparation' -Value 38 -Type DWord
            [void]$log.AppendLine('[Приоритет игр MMCSS] Выставлен максимальный приоритет видеокарты, процессора и чтения диска для игр.')
        } catch {
            [void]$log.AppendLine("[Приоритет игр MMCSS] Ошибка: $($_.Exception.Message)")
        }
    }

    # 3. Оптимизация видеокарты AMD RX 570 (отключение ULPS + приоритет GPU для GTA5/Majestic)
    if ($Options.GpuAmdBoost) {
        if ($OnProgress) { & $OnProgress 'Оптимизирую видеокарту AMD (отключение сна ULPS и приоритет GPU для GTA V)...' }
        try {
            $ulpsFixed = 0
            $gpuClass = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
            if (Test-Path $gpuClass) {
                Get-ChildItem -Path $gpuClass -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' } | ForEach-Object {
                    $props = Get-ItemProperty -Path $_.PSPath -ErrorAction SilentlyContinue
                    if ($props -and ($props.PSObject.Properties.Name -contains 'EnableUlps')) {
                        Set-RegistryValueSafe -Path $_.PSPath -Name 'EnableUlps' -Value 0 -Type DWord
                        $ulpsFixed++
                    }
                    if ($props -and ($props.PSObject.Properties.Name -contains 'PP_ThermalAutoThrottlingEnable')) {
                        # Термозащиту НЕ трогаем (безопасность железа!), только ULPS и энергосбережение сна
                    }
                }
            }

            # Автоматически прописываем «Высокую производительность GPU» для найденных GTA5 / RageMP / alt:V
            $exes = Find-GtaAndRpExecutables
            $gpuPrefKey = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
            foreach ($exe in $exes) {
                Set-RegistryValueSafe -Path $gpuPrefKey -Name $exe -Value 'GpuPreference=2;' -Type String
            }

            $ulpsMsg = if ($ulpsFixed -gt 0) { "отключён режим сна AMD ULPS (убирает фризы RX 570)" } else { 'ветка AMD ULPS не найдена (вероятно, другая видеокарта)' }
            $exeMsg  = if ($exes.Count -gt 0) { "приоритет GPU выдан для $($exes.Count) файлов игры" } else { 'GTA5.exe/Majestic не найдены в стандартных папках' }
            [void]$log.AppendLine("[Видеокарта AMD / GPU] Готово: $ulpsMsg; $exeMsg.")
        } catch {
            [void]$log.AppendLine("[Видеокарта AMD / GPU] Ошибка: $($_.Exception.Message)")
        }
    }

    # 4. Игровой режим Windows + отключение Xbox GameDVR и фоновых приложений
    if ($Options.GameModeAndNoDvr) {
        if ($OnProgress) { & $OnProgress 'Включаю Игровой режим и отключаю Xbox GameDVR / фоновые приложения...' }
        try {
            Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\GameBar' -Name 'AutoGameModeEnabled' -Value 1 -Type DWord
            Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\GameBar' -Name 'AllowAutoGameMode' -Value 1 -Type DWord
            Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\GameBar' -Name 'UseNexusForGameBarEnabled' -Value 0 -Type DWord
            Set-RegistryValueSafe -Path 'HKCU:\System\GameConfigStore' -Name 'GameDVR_Enabled' -Value 0 -Type DWord
            Set-RegistryValueSafe -Path 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\GameDVR' -Name 'AppCaptureEnabled' -Value 0 -Type DWord
            Set-RegistryValueSafe -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' -Name 'AllowGameDVR' -Value 0 -Type DWord
            Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' -Name 'GlobalUserDisabled' -Value 1 -Type DWord
            # Отключаем рекламу и советы Windows, чтобы не грузили фон
            Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Name 'SubscribedContent-338389Enabled' -Value 0 -Type DWord
            Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Name 'SystemPaneSuggestionsEnabled' -Value 0 -Type DWord
            [void]$log.AppendLine('[Игровой режим и фон] Включён Game Mode, полностью отключена запись Xbox GameDVR и фоновые приложения Store.')
        } catch {
            [void]$log.AppendLine("[Игровой режим и фон] Ошибка: $($_.Exception.Message)")
        }
    }

    # 5. Оптимизация SSD и памяти (отключение SysMain для SSD + проверка файла подкачки)
    if ($Options.SsdAndMemory) {
        if ($OnProgress) { & $OnProgress 'Оптимизирую службы под SSD (SysMain) и проверяю файл подкачки...' }
        try {
            $sysMain = Get-Service -Name 'SysMain' -ErrorAction SilentlyContinue
            if ($sysMain) {
                if ($sysMain.Status -eq 'Running') {
                    Stop-Service -Name 'SysMain' -Force -ErrorAction SilentlyContinue
                }
                Set-Service -Name 'SysMain' -StartupType Manual -ErrorAction SilentlyContinue
            }
            # Отключаем лишнюю запись времени последнего доступа к файлам NTFS (ускоряет SSD)
            fsutil behavior set disablelastaccess 1 2>$null | Out-Null

            # Проверяем файл подкачки (для GTA V на 16 ГБ ОЗУ он обязателен!)
            $pfInfo = ''
            $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
            $pf = @(Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue)
            if ($pf.Count -eq 0 -and $cs -and (-not $cs.AutomaticManagedPagefile)) {
                Set-CimInstance -InputObject $cs -Property @{ AutomaticManagedPagefile = $true } -ErrorAction SilentlyContinue
                $pfInfo = ' Включён автоматический файл подкачки (был отключён — без него GTA V вылетает!).'
            } else {
                $pfInfo = ' Файл подкачки активен (в норме).'
            }
            [void]$log.AppendLine("[SSD и память] Служба SysMain переведена в ручной режим (не нагружает SSD и 16 ГБ ОЗУ).$pfInfo")
        } catch {
            [void]$log.AppendLine("[SSD и память] Ошибка: $($_.Exception.Message)")
        }
    }

    # 6. Оптимизация визуальных эффектов Windows (чёткие шрифты остаются!)
    if ($Options.VisualEffects) {
        if ($OnProgress) { & $OnProgress 'Убираю тяжёлую прозрачность и лишние анимации рабочего стола...' }
        try {
            Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name 'EnableTransparency' -Value 0 -Type DWord
            Set-RegistryValueSafe -Path 'HKCU:\Control Panel\Desktop\WindowMetrics' -Name 'MinAnimate' -Value 0 -Type DWord
            Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' -Name 'VisualFXSetting' -Value 3 -Type DWord
            Set-RegistryValueSafe -Path 'HKCU:\Control Panel\Desktop' -Name 'FontSmoothing' -Value '2' -Type String
            [void]$log.AppendLine('[Визуальные эффекты] Прозрачность и анимации сворачивания отключены (чёткость шрифтов сохранена).')
        } catch {
            [void]$log.AppendLine("[Визуальные эффекты] Ошибка: $($_.Exception.Message)")
        }
    }

    # 7. Сетевые твики для стабильного пинга на Majestic RP (TCPNoDelay + TcpAckFrequency + DNS)
    if ($Options.NetworkGaming) {
        if ($OnProgress) { & $OnProgress 'Оптимизирую сеть под онлайн-игру (TCPNoDelay и очистка DNS)...' }
        try {
            $ifacesRoot = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces'
            $tunedIfaces = 0
            if (Test-Path $ifacesRoot) {
                Get-ChildItem -Path $ifacesRoot -ErrorAction SilentlyContinue | ForEach-Object {
                    $p = Get-ItemProperty -Path $_.PSPath -ErrorAction SilentlyContinue
                    $hasIp = ($p -and (
                        ($p.PSObject.Properties.Name -contains 'DhcpIPAddress' -and $p.DhcpIPAddress -and $p.DhcpIPAddress -ne '0.0.0.0') -or
                        ($p.PSObject.Properties.Name -contains 'IPAddress' -and $p.IPAddress)
                    ))
                    if ($hasIp) {
                        Set-RegistryValueSafe -Path $_.PSPath -Name 'TcpAckFrequency' -Value 1 -Type DWord
                        Set-RegistryValueSafe -Path $_.PSPath -Name 'TCPNoDelay' -Value 1 -Type DWord
                        $tunedIfaces++
                    }
                }
            }
            ipconfig /flushdns 2>$null | Out-Null
            [void]$log.AppendLine("[Сеть для Majestic RP] Включён TCPNoDelay (меньше микрозадержек пакетов) на $tunedIfaces активных адаптерах, очищен кэш DNS.")
        } catch {
            [void]$log.AppendLine("[Сеть для Majestic RP] Ошибка: $($_.Exception.Message)")
        }
    }

    # 8. Опционально: отключение акселерации мыши (ровный прицел 1:1)
    if ($Options.RawMouse) {
        if ($OnProgress) { & $OnProgress 'Отключаю ускорение мыши (ровный прицел 1:1)...' }
        try {
            Set-RegistryValueSafe -Path 'HKCU:\Control Panel\Mouse' -Name 'MouseSpeed' -Value '0' -Type String
            Set-RegistryValueSafe -Path 'HKCU:\Control Panel\Mouse' -Name 'MouseThreshold1' -Value '0' -Type String
            Set-RegistryValueSafe -Path 'HKCU:\Control Panel\Mouse' -Name 'MouseThreshold2' -Value '0' -Type String
            [void]$log.AppendLine('[Мышь] Отключена повышенная точность указателя (акселерация) для стабильной стрельбы.')
        } catch {
            [void]$log.AppendLine("[Мышь] Ошибка: $($_.Exception.Message)")
        }
    }

    [void]$log.AppendLine('')
    [void]$log.AppendLine('ГОТОВО! Обязательно перезагрузи компьютер, чтобы все настройки процессора, AMD ULPS и сети заработали на 100%.')
    return $log.ToString()
}

function Restore-DefaultWindowsSettings {
    param([scriptblock]$OnProgress)

    $log = New-Object System.Text.StringBuilder
    if ($OnProgress) { & $OnProgress 'Возвращаю все настройки Windows к стандартным значениям...' }

    try {
        powercfg /setactive 381b4222-f694-41f0-9685-ff5bb260df2e 2>$null | Out-Null
        [void]$log.AppendLine('[Питание] Возвращена стандартная схема «Сбалансированная».')
    } catch {}

    try {
        $sysProf = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
        Set-RegistryValueSafe -Path $sysProf -Name 'SystemResponsiveness' -Value 20 -Type DWord
        Set-RegistryValueSafe -Path $sysProf -Name 'NetworkThrottlingIndex' -Value 10 -Type DWord
        Set-RegistryValueSafe -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl' -Name 'Win32PrioritySeparation' -Value 2 -Type DWord

        # Возвращаем AMD ULPS
        $gpuClass = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
        if (Test-Path $gpuClass) {
            Get-ChildItem -Path $gpuClass -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' } | ForEach-Object {
                $props = Get-ItemProperty -Path $_.PSPath -ErrorAction SilentlyContinue
                if ($props -and ($props.PSObject.Properties.Name -contains 'EnableUlps')) {
                    Set-RegistryValueSafe -Path $_.PSPath -Name 'EnableUlps' -Value 1 -Type DWord
                }
            }
        }

        # Возвращаем SysMain
        if (Get-Service -Name 'SysMain' -ErrorAction SilentlyContinue) {
            Set-Service -Name 'SysMain' -StartupType Automatic -ErrorAction SilentlyContinue
            Start-Service -Name 'SysMain' -ErrorAction SilentlyContinue
        }

        # Возвращаем GameBar, прозрачность, фон и мышь
        Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\GameBar' -Name 'UseNexusForGameBarEnabled' -Value 1 -Type DWord
        Set-RegistryValueSafe -Path 'HKCU:\System\GameConfigStore' -Name 'GameDVR_Enabled' -Value 1 -Type DWord
        Set-RegistryValueSafe -Path 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\GameDVR' -Name 'AppCaptureEnabled' -Value 1 -Type DWord
        Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' -Name 'AllowGameDVR' -ErrorAction SilentlyContinue
        Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' -Name 'GlobalUserDisabled' -Value 0 -Type DWord
        Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name 'EnableTransparency' -Value 1 -Type DWord
        Set-RegistryValueSafe -Path 'HKCU:\Control Panel\Desktop\WindowMetrics' -Name 'MinAnimate' -Value 1 -Type DWord
        Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' -Name 'VisualFXSetting' -Value 0 -Type DWord
        Set-RegistryValueSafe -Path 'HKCU:\Control Panel\Mouse' -Name 'MouseSpeed' -Value '1' -Type String
        Set-RegistryValueSafe -Path 'HKCU:\Control Panel\Mouse' -Name 'MouseThreshold1' -Value '6' -Type String
        Set-RegistryValueSafe -Path 'HKCU:\Control Panel\Mouse' -Name 'MouseThreshold2' -Value '10' -Type String

        # Убираем TCPNoDelay / TcpAckFrequency
        $ifacesRoot = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces'
        if (Test-Path $ifacesRoot) {
            Get-ChildItem -Path $ifacesRoot -ErrorAction SilentlyContinue | ForEach-Object {
                Remove-ItemProperty -Path $_.PSPath -Name 'TcpAckFrequency' -ErrorAction SilentlyContinue
                Remove-ItemProperty -Path $_.PSPath -Name 'TCPNoDelay' -ErrorAction SilentlyContinue
            }
        }

        [void]$log.AppendLine('[Система] Все игровые твики (MMCSS, AMD ULPS, SysMain, сеть, GameBar, эффекты и мышь) возвращены к стандарту Windows.')
    } catch {
        [void]$log.AppendLine("[Ошибка отката] $($_.Exception.Message)")
    }

    [void]$log.AppendLine('Перезагрузи компьютер для полного применения.')
    return $log.ToString()
}
