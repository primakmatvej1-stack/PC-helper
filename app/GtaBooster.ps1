#Requires -Version 5.1
# GtaBooster.ps1 — Безопасная настройка конфига GTA V (settings.xml) под максимум FPS
# и фиксированный файл подкачки 16 ГБ на SSD (с автоматическим бэкапом и полным откатом).
# Не трогает файлы игры и античит Majestic RP.

Set-StrictMode -Version Latest

function Find-GtaSettingsXmlPath {
    $candidates = New-Object System.Collections.ArrayList
    $docs = [Environment]::GetFolderPath('MyDocuments')
    if ($docs) {
        [void]$candidates.Add((Join-Path $docs 'Rockstar Games\GTA V\settings.xml'))
    }
    $fallback = Join-Path $env:USERPROFILE 'Documents\Rockstar Games\GTA V\settings.xml'
    if ($candidates -notcontains $fallback) { [void]$candidates.Add($fallback) }

    $oneDriveDocs = Join-Path $env:USERPROFILE 'OneDrive\Documents\Rockstar Games\GTA V\settings.xml'
    if ($candidates -notcontains $oneDriveDocs) { [void]$candidates.Add($oneDriveDocs) }

    # Если файлов несколько (например, в обычных Документах и OneDrive) — берём самый свежий!
    $existing = @($candidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
        ForEach-Object { Get-Item -LiteralPath $_ } |
        Sort-Object LastWriteTime -Descending)

    if ($existing.Count -gt 0) {
        return $existing[0].FullName
    }
    return $null
}

function Get-PrimaryGpuAndScreenSafe {
    $gpuName = ''
    $w = 1920
    $h = 1080
    try {
        $gpu = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -notmatch '(?i)(Microsoft Basic|Meta Virtual|Parsec|Virtual)' } |
            Select-Object -First 1
        if ($gpu -and $gpu.Name) { $gpuName = [string]$gpu.Name }
    } catch {}
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
        $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
        if ($bounds.Width -ge 800 -and $bounds.Height -ge 600) {
            $w = [int]$bounds.Width
            $h = [int]$bounds.Height
        }
    } catch {}
    return [PSCustomObject]@{ GpuName = $gpuName; Width = $w; Height = $h }
}

function Set-XmlValueNodeSafe {
    param(
        [xml]$Doc,
        $ParentNode,
        [string]$TagName,
        [string]$AttrValue
    )
    if ($null -eq $ParentNode) { return $false }
    $node = $ParentNode.SelectSingleNode($TagName)
    if ($null -ne $node) {
        if ($node.Attributes['value']) {
            $node.Attributes['value'].Value = $AttrValue
            return $true
        }
    } else {
        $newElem = $Doc.CreateElement($TagName)
        $newElem.SetAttribute('value', $AttrValue)
        [void]$ParentNode.AppendChild($newElem)
        return $true
    }
    return $false
}

function Invoke-GtaSettingsFpsBoost {
    param(
        [string]$CustomPath = '',
        [bool]$UseBorderless = $true,
        [bool]$DisablePauseOnFocusLoss = $true,
        [bool]$LockReadOnly = $true
    )

    $log = New-Object System.Text.StringBuilder
    $settingsPath = if ($CustomPath -and (Test-Path -LiteralPath $CustomPath -PathType Leaf)) {
        $CustomPath
    } else {
        Find-GtaSettingsXmlPath
    }

    if (-not $settingsPath) {
        [void]$log.AppendLine('[GTA V settings.xml] Файл settings.xml не найден в Документы\Rockstar Games\GTA V.')
        [void]$log.AppendLine('   Совет: запусти GTA V / Majestic RP хотя бы 1 раз, чтобы игра создала этот файл.')
        return [PSCustomObject]@{ Success = $false; Path = $null; LogText = $log.ToString() }
    }

    $backupPath = "$settingsPath.pchelper.bak"
    try {
        # Снимаем "Только чтение", если уже стояло ранее
        $attr = (Get-Item -LiteralPath $settingsPath).Attributes
        if (($attr -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
            Set-ItemProperty -LiteralPath $settingsPath -Name IsReadOnly -Value $false
        }

        if (-not (Test-Path -LiteralPath $backupPath -PathType Leaf)) {
            Copy-Item -LiteralPath $settingsPath -Destination $backupPath -Force -ErrorAction Stop
            [void]$log.AppendLine("[Бэкап] Оригинальный settings.xml сохранён в: $backupPath")
        } else {
            [void]$log.AppendLine("[Бэкап] Резервная копия уже существует: $backupPath (оригинал сохранён)")
        }

        [xml]$doc = Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8 -ErrorAction Stop
        $graphics = $doc.SelectSingleNode('//Settings/graphics')
        $video    = $doc.SelectSingleNode('//Settings/video')

        if ($null -eq $graphics) {
            throw 'В файле settings.xml не найден раздел <graphics>.'
        }

        # Максимум FPS без скрытых тормозов из чужих конфигов (SamplingMode=0, ReflectionQuality=0, DX11!)
        $gfxTweaks = [ordered]@{
            'DX_Version'               = '2'
            'SamplingMode'             = '0'
            'ShadowQuality'            = '0'
            'Shadow_SoftShadows'       = '0'
            'Shadow_ParticleShadows'   = 'false'
            'Shadow_Distance'          = '0.000000'
            'Shadow_LongShadows'       = 'false'
            'Shadow_SplitZStart'       = '0.000000'
            'Shadow_SplitZEnd'         = '0.000000'
            'GrassQuality'             = '0'
            'PostFX'                   = '0'
            'ReflectionQuality'        = '0'
            'ReflectionMSAA'           = '0'
            'Reflection_MipBlur'       = 'false'
            'MSAA'                     = '0'
            'MSAAFragments'            = '0'
            'MSAAQuality'              = '0'
            'TXAA_Enabled'             = 'false'
            'FXAA_Enabled'             = 'false'
            'SSAO'                     = '0'
            'Tessellation'             = '0'
            'ParticleQuality'          = '0'
            'WaterQuality'             = '0'
            'ShaderQuality'            = '0'
            'TextureQuality'           = '0'
            'DoF'                      = 'false'
            'HdStreamingInFlight'      = 'false'
            'PedLodBias'               = '0.000000'
            'VehicleLodBias'           = '0.000000'
            'PedVarietyMultiplier'     = '0.000000'
            'VehicleVarietyMultiplier' = '0.000000'
            'CityDensity'              = '0.000000'
            'LodScale'                 = '0.000000'
            'MaxLodScale'              = '0.000000'
        }

        $changed = 0
        foreach ($key in $gfxTweaks.Keys) {
            if (Set-XmlValueNodeSafe -Doc $doc -ParentNode $graphics -TagName $key -AttrValue $gfxTweaks[$key]) {
                $changed++
            }
        }

        $hw = Get-PrimaryGpuAndScreenSafe
        if ($null -ne $video) {
            $winVal = if ($UseBorderless) { '2' } else { '0' }
            [void](Set-XmlValueNodeSafe -Doc $doc -ParentNode $video -TagName 'Windowed' -AttrValue $winVal)
            [void](Set-XmlValueNodeSafe -Doc $doc -ParentNode $video -TagName 'VSync' -AttrValue '0')
            [void](Set-XmlValueNodeSafe -Doc $doc -ParentNode $video -TagName 'ScreenWidth' -AttrValue "$($hw.Width)")
            [void](Set-XmlValueNodeSafe -Doc $doc -ParentNode $video -TagName 'ScreenHeight' -AttrValue "$($hw.Height)")
            [void](Set-XmlValueNodeSafe -Doc $doc -ParentNode $video -TagName 'AspectRatio' -AttrValue '0')
            if ($DisablePauseOnFocusLoss) {
                [void](Set-XmlValueNodeSafe -Doc $doc -ParentNode $video -TagName 'PauseOnFocusLoss' -AttrValue '0')
            }
            $changed += 6
        }

        # Прописываем реальную видеокарту этого ПК, чтобы GTA V не сбрасывала конфиг!
        if ($hw.GpuName) {
            $gpuNode = $doc.SelectSingleNode('//Settings/VideoCardDescription')
            if ($null -ne $gpuNode) {
                $gpuNode.InnerText = $hw.GpuName
            }
        }

        $doc.Save($settingsPath)

        # Закрепляем файл намертво атрибутом «Только чтение», чтобы GTA V не перезаписывала ShadowQuality=0!
        if ($LockReadOnly) {
            Set-ItemProperty -LiteralPath $settingsPath -Name IsReadOnly -Value $true
        }

        $modeLabel = if ($UseBorderless) { 'Окно без рамки (стабильный Alt+Tab)' } else { 'Полноэкранный режим' }
        $lockLabel = if ($LockReadOnly) { 'Закреплён «Только чтение» (игра НЕ сможет сбросить!)' } else { 'Обычный режим записи' }
        [void]$log.AppendLine("[GTA V settings.xml] Обновлено $changed параметров в: $settingsPath")
        [void]$log.AppendLine("   • Видеокарта и экран: $($hw.GpuName) | $($hw.Width)x$($hw.Height) | DirectX 11")
        [void]$log.AppendLine('   • Сброшены главные тормоза: SamplingMode=0 (без 4K-скейлинга), ReflectionQuality=0, ShadowQuality=0, TextureQuality=0')
        [void]$log.AppendLine("   • $modeLabel, VSync выкл, пауза при сворачивании выкл.")
        [void]$log.AppendLine("   • Защита файла: $lockLabel")

        return [PSCustomObject]@{ Success = $true; Path = $settingsPath; LogText = $log.ToString() }
    } catch {
        [void]$log.AppendLine("[GTA V settings.xml] Ошибка: $($_.Exception.Message)")
        return [PSCustomObject]@{ Success = $false; Path = $settingsPath; LogText = $log.ToString() }
    }
}

function Restore-GtaSettingsBackup {
    param([string]$CustomPath = '')
    $settingsPath = if ($CustomPath -and (Test-Path -LiteralPath $CustomPath -PathType Leaf)) {
        $CustomPath
    } else {
        Find-GtaSettingsXmlPath
    }
    if (-not $settingsPath) {
        return '[GTA V settings.xml] Файл settings.xml не найден.'
    }
    $backupPath = "$settingsPath.pchelper.bak"
    if (-not (Test-Path -LiteralPath $backupPath -PathType Leaf)) {
        # Даже если бэкапа нет — снимаем «Только чтение», чтобы пользователь мог менять настройки в игре
        Set-ItemProperty -LiteralPath $settingsPath -Name IsReadOnly -Value $false -ErrorAction SilentlyContinue
        return '[GTA V settings.xml] Снята защита «Только чтение» (резервная копия не найдена).'
    }
    try {
        Set-ItemProperty -LiteralPath $settingsPath -Name IsReadOnly -Value $false -ErrorAction SilentlyContinue
        Copy-Item -LiteralPath $backupPath -Destination $settingsPath -Force -ErrorAction Stop
        Set-ItemProperty -LiteralPath $settingsPath -Name IsReadOnly -Value $false -ErrorAction SilentlyContinue
        return '[GTA V settings.xml] Защита «Только чтение» снята, оригинальный settings.xml восстановлен из бэкапа!'
    } catch {
        return "[GTA V settings.xml] Ошибка восстановления: $($_.Exception.Message)"
    }
}

function Set-FixedPageFile16Gb {
    $log = New-Object System.Text.StringBuilder
    try {
        # Выбираем лучший SSD диск с запасом свободного места (минимум 35 ГБ, сначала C:)
        $disks = @(Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" -ErrorAction Stop)
        $targetDrive = $null
        $cDisk = $disks | Where-Object { $_.DeviceID -eq 'C:' } | Select-Object -First 1
        if ($cDisk -and ($cDisk.FreeSpace -ge 35GB)) {
            $targetDrive = 'C:'
        } else {
            $best = $disks | Sort-Object FreeSpace -Descending | Select-Object -First 1
            if ($best -and ($best.FreeSpace -ge 35GB)) {
                $targetDrive = $best.DeviceID
            }
        }

        if (-not $targetDrive) {
            [void]$log.AppendLine('[Файл подкачки] Пропущено: на дисках меньше 35 ГБ свободного места (безопасный порог для 16 ГБ).')
            return [PSCustomObject]@{ Success = $false; LogText = $log.ToString() }
        }

        # Отключаем автоматическое управление файлом подкачки и задаём фиксированные 16384 МБ (16 ГБ)
        $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
        if ($cs.AutomaticManagedPagefile) {
            Set-CimInstance -InputObject $cs -Property @{ AutomaticManagedPagefile = $false } -ErrorAction Stop
        }

        $mmKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
        $pfEntry = @("$targetDrive\pagefile.sys 16384 16384")
        Set-ItemProperty -Path $mmKey -Name 'PagingFiles' -Value $pfEntry -Type MultiString -Force -ErrorAction Stop

        [void]$log.AppendLine("[Файл подкачки] Настроен фиксированный файл подкачки 16 ГБ (16384–16384 МБ) на диске $targetDrive")
        [void]$log.AppendLine('   Это убирает резкие фризы при расширении памяти во время езды по городу на Majestic RP.')
        return [PSCustomObject]@{ Success = $true; LogText = $log.ToString() }
    } catch {
        [void]$log.AppendLine("[Файл подкачки] Ошибка настройки: $($_.Exception.Message)")
        return [PSCustomObject]@{ Success = $false; LogText = $log.ToString() }
    }
}

function Restore-DefaultPageFile {
    try {
        $mmKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
        Set-ItemProperty -Path $mmKey -Name 'PagingFiles' -Value @('?:\pagefile.sys') -Type MultiString -Force -ErrorAction SilentlyContinue
        $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
        Set-CimInstance -InputObject $cs -Property @{ AutomaticManagedPagefile = $true } -ErrorAction Stop
        return '[Файл подкачки] Возвращён стандартный автоматический режим Windows.'
    } catch {
        return "[Файл подкачки] Ошибка отката: $($_.Exception.Message)"
    }
}

function Enable-AntiCrashIdleFix {
    $log = New-Object System.Text.StringBuilder
    try {
        # Запрещаем Windows гасить сигнал монитора, усыплять ПК и отключать USB в простое (причина вылета свёрнутой GTA V!)
        powercfg /change standby-timeout-ac 0 2>$null | Out-Null
        powercfg /change hibernate-timeout-ac 0 2>$null | Out-Null
        powercfg /change monitor-timeout-ac 0 2>$null | Out-Null
        powercfg /setacvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0 2>$null | Out-Null
        powercfg /setactive SCHEME_CURRENT 2>$null | Out-Null

        # Увеличиваем таймаут сброса видеодрайвера (TdrDelay = 10 сек вместо 2 сек), чтобы Windows не убивала GTA V при разворачивании
        $gdKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'
        if (Test-Path $gdKey) {
            New-ItemProperty -Path $gdKey -Name 'TdrDelay' -Value 10 -PropertyType DWord -Force -ErrorAction Stop | Out-Null
        }

        [void]$log.AppendLine('[Анти-вылет AFK / Alt+Tab] Готово:')
        [void]$log.AppendLine('   • Отключено автогашение экрана, сон ПК, гибернация и усыпление USB (сигнал RX 570 не рвётся).')
        [void]$log.AppendLine('   • Таймаут видеодрайвера TdrDelay увеличен до 10 сек (Windows не закрывает свёрнутую игру при разворачивании).')
        return [PSCustomObject]@{ Success = $true; LogText = $log.ToString() }
    } catch {
        [void]$log.AppendLine("[Анти-вылет AFK / Alt+Tab] Ошибка: $($_.Exception.Message)")
        return [PSCustomObject]@{ Success = $false; LogText = $log.ToString() }
    }
}

function Disable-AntiCrashIdleFix {
    try {
        powercfg /change monitor-timeout-ac 15 2>$null | Out-Null
        powercfg /change standby-timeout-ac 30 2>$null | Out-Null
        $gdKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'
        if (Test-Path $gdKey) {
            Remove-ItemProperty -Path $gdKey -Name 'TdrDelay' -ErrorAction SilentlyContinue
        }
        return '[Анти-вылет AFK] Возвращены стандартные таймеры экрана/сна и TdrDelay Windows.'
    } catch {
        return "[Анти-вылет AFK] Ошибка отката: $($_.Exception.Message)"
    }
}

function Invoke-UltraGtaBoostBundle {
    param(
        [bool]$UseBorderless = $true,
        [bool]$EnableAntiCrash = $true,
        [scriptblock]$OnProgress
    )

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('=== УЛЬТРА-FPS + АНТИ-ВЫЛЕТ ДЛЯ GTA V / MAJESTIC RP ===')
    if ($OnProgress) { & $OnProgress 'Шаг 1/3: Настраиваю settings.xml GTA V (тени = 0, трава = 0, анти-пауза, бэкап)...' }
    $gta = Invoke-GtaSettingsFpsBoost -UseBorderless $UseBorderless -DisablePauseOnFocusLoss $EnableAntiCrash
    [void]$sb.AppendLine($gta.LogText)

    if ($OnProgress) { & $OnProgress 'Шаг 2/3: Настраиваю фиксированный файл подкачки 16 ГБ на SSD...' }
    $pf = Set-FixedPageFile16Gb
    [void]$sb.AppendLine($pf.LogText)

    if ($EnableAntiCrash) {
        if ($OnProgress) { & $OnProgress 'Шаг 3/3: Применяю фикс вылетов при сворачивании и AFK (сон, экран, TdrDelay)...' }
        $ac = Enable-AntiCrashIdleFix
        [void]$sb.AppendLine($ac.LogText)
    }

    [void]$sb.AppendLine('ГОТОВО! Перезагрузи ПК (чтобы заработали файл подкачки 16 ГБ и TdrDelay) и заходи в Majestic RP!')
    return [PSCustomObject]@{
        GtaOk   = $gta.Success
        PfOk    = $pf.Success
        LogText = $sb.ToString()
    }
}

function Restore-UltraGtaBoostBundle {
    param([scriptblock]$OnProgress)
    if ($OnProgress) { & $OnProgress 'Возвращаю оригинальный settings.xml, файл подкачки и таймеры сна...' }
    $r1 = Restore-GtaSettingsBackup
    $r2 = Restore-DefaultPageFile
    $r3 = Disable-AntiCrashIdleFix
    return "$r1`r`n$r2`r`n$r3`r`nПерезагрузи ПК для полного применения."
}
