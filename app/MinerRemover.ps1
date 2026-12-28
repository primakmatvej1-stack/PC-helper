#Requires -Version 5.1
# MinerRemover.ps1 — Безопасное точечное удаление конкретного найденного майнера
# (C:\ProgramData\MicrosoftDrive\winwm.scr), его задач-сторожей, служб, WMI-подписок
# и опасных исключений Windows Defender. Не трогает системные файлы Windows.

Set-StrictMode -Version Latest

function Remove-DetectedMinerSafe {
    param([scriptblock]$OnProgress)

    $log = New-Object System.Text.StringBuilder
    $targetDir  = 'C:\ProgramData\MicrosoftDrive'
    $matchRegex = '(?i)(MicrosoftDrive|winwm\.scr|87\.251\.87\.233)'

    [void]$log.AppendLine('=================================================================')
    [void]$log.AppendLine("ОТЧЁТ ТОЧЕЧНОГО УДАЛЕНИЯ МАЙНЕРА — $(Get-Date -Format 'dd.MM.yyyy HH:mm:ss')")
    [void]$log.AppendLine('=================================================================')

    # 1. Останавливаем процессы майнера (winwm.scr и всё из C:\ProgramData\MicrosoftDrive)
    if ($OnProgress) { & $OnProgress 'Шаг 1/6: Останавливаю процессы майнера (winwm.scr)...' }
    $killedCount = 0
    try {
        $procs = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)
        foreach ($p in $procs) {
            $exe = if ($p.ExecutablePath) { [string]$p.ExecutablePath } else { '' }
            $cmd = if ($p.CommandLine) { [string]$p.CommandLine } else { '' }
            $nm  = if ($p.Name) { [string]$p.Name } else { '' }
            if (($nm -match '(?i)^winwm\.scr$') -or ($exe -match $matchRegex) -or ($cmd -match $matchRegex)) {
                try {
                    Stop-Process -Id ([int]$p.ProcessId) -Force -ErrorAction Stop
                    $killedCount++
                    [void]$log.AppendLine("[Процесс] ОСТАНОВЛЕН: $nm (PID $($p.ProcessId)) -> $exe")
                } catch {
                    [void]$log.AppendLine("[Процесс] Не удалось остановить PID $($p.ProcessId): $($_.Exception.Message)")
                }
            }
        }
        if ($killedCount -eq 0) {
            [void]$log.AppendLine('[Процесс] Активный процесс winwm.scr сейчас не найден (возможно, уже остановлен).')
        }
    } catch {
        [void]$log.AppendLine("[Процесс] Ошибка поиска: $($_.Exception.Message)")
    }

    # 2. Ищем и удаляем скрытые задачи Планировщика (сторожей, которые перезапускают майнер)
    if ($OnProgress) { & $OnProgress 'Шаг 2/6: Ищу и удаляю задачи-сторожа в Планировщике задач...' }
    $removedTasks = 0
    try {
        $allTasks = @(Get-ScheduledTask -ErrorAction Stop)
        foreach ($t in $allTasks) {
            $actParts = @()
            foreach ($act in @($t.Actions)) {
                if ($null -eq $act) { continue }
                $ex = if ($act.PSObject.Properties.Name -contains 'Execute') { [string]$act.Execute } else { '' }
                $ar = if ($act.PSObject.Properties.Name -contains 'Arguments') { [string]$act.Arguments } else { '' }
                $pair = "$ex $ar".Trim()
                if ($pair) { $actParts += $pair }
            }
            $actStr = $actParts -join ' ; '
            $fullName = "$($t.TaskPath)$($t.TaskName)"
            if (($actStr -match $matchRegex) -or ($fullName -match $matchRegex)) {
                try {
                    Unregister-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -Confirm:$false -ErrorAction Stop
                    $removedTasks++
                    [void]$log.AppendLine("[Планировщик] УДАЛЕНА задача-сторож: $fullName -> $actStr")
                } catch {
                    [void]$log.AppendLine("[Планировщик] Ошибка удаления $fullName : $($_.Exception.Message)")
                }
            }
        }
        if ($removedTasks -eq 0) {
            [void]$log.AppendLine('[Планировщик] Прямых задач на MicrosoftDrive/winwm.scr не найдено.')
        }
    } catch {
        [void]$log.AppendLine("[Планировщик] Не удалось прочитать задачи: $($_.Exception.Message)")
    }

    # 3. Проверяем службы Windows, автозагрузку и WMI-подписки на ссылки на MicrosoftDrive / winwm
    if ($OnProgress) { & $OnProgress 'Шаг 3/6: Проверяю службы, автозагрузку и WMI на хвосты майнера...' }
    try {
        $svcs = @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue)
        foreach ($sv in $svcs) {
            $pn = if ($sv.PathName) { [string]$sv.PathName } else { '' }
            if (($pn -match $matchRegex) -or ($sv.Name -match $matchRegex)) {
                try {
                    Stop-Service -Name $sv.Name -Force -ErrorAction SilentlyContinue
                    sc.exe delete "$($sv.Name)" 2>$null | Out-Null
                    [void]$log.AppendLine("[Служба] УДАЛЕНА служба майнера: $($sv.Name) -> $pn")
                } catch {
                    [void]$log.AppendLine("[Служба] Ошибка удаления $($sv.Name): $($_.Exception.Message)")
                }
            }
        }
    } catch {}

    # Реестр автозагрузки (только точное совпадение с MicrosoftDrive / winwm.scr)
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
            $props = Get-ItemProperty -Path $rk -ErrorAction SilentlyContinue
            foreach ($p in $props.PSObject.Properties) {
                if ($p.Name -in @('PSPath', 'PSParentPath', 'PSChildName', 'PSDrive', 'PSProvider')) { continue }
                if (([string]$p.Value -match $matchRegex) -or ($p.Name -match $matchRegex)) {
                    Remove-ItemProperty -Path $rk -Name $p.Name -Force -ErrorAction SilentlyContinue
                    [void]$log.AppendLine("[Автозагрузка] УДАЛЕНА запись: [$rk] $($p.Name) = $($p.Value)")
                }
            }
        } catch {}
    }

    # 4. Снимаем опасные исключения из Windows Defender (чтобы родной антивирус снова видел угрозы!)
    if ($OnProgress) { & $OnProgress 'Шаг 4/6: Убираю опасные исключения из Windows Defender...' }
    $removedEx = 0
    try {
        $pref = Get-MpPreference -ErrorAction Stop
        $exPaths = @()
        $exProcs = @()
        $exExts  = @()
        if ($pref.PSObject.Properties.Name -contains 'ExclusionPath' -and $null -ne $pref.ExclusionPath) {
            $exPaths = @($pref.ExclusionPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        }
        if ($pref.PSObject.Properties.Name -contains 'ExclusionProcess' -and $null -ne $pref.ExclusionProcess) {
            $exProcs = @($pref.ExclusionProcess | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        }
        if ($pref.PSObject.Properties.Name -contains 'ExclusionExtension' -and $null -ne $pref.ExclusionExtension) {
            $exExts = @($pref.ExclusionExtension | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        }

        foreach ($ep in $exPaths) {
            if (($ep -match $matchRegex) -or ($ep -match '^[A-Za-z]:\\?$') -or ($ep -match '(?i)^[A-Za-z]:\\(ProgramData|Users\\Public|Windows\\Temp)\\?$') -or ($ep -match '(?i)\\AppData\\Local\\Temp\\?$')) {
                try {
                    Remove-MpPreference -ExclusionPath $ep -ErrorAction Stop
                    $removedEx++
                    [void]$log.AppendLine("[Defender] УБРАНО опасное исключение папки: $ep")
                } catch {
                    [void]$log.AppendLine("[Defender] Не удалось убрать исключение $ep : $($_.Exception.Message)")
                }
            }
        }
        foreach ($epr in $exProcs) {
            if (($epr -match $matchRegex) -or ($epr -match '(?i)(xmrig|miner|winwm)')) {
                try {
                    Remove-MpPreference -ExclusionProcess $epr -ErrorAction Stop
                    $removedEx++
                    [void]$log.AppendLine("[Defender] УБРАНО опасное исключение процесса: $epr")
                } catch {}
            }
        }
        foreach ($eex in $exExts) {
            if ($eex -match '(?i)^\.?(scr|exe|dll|ps1|bat|vbs)$') {
                try {
                    Remove-MpPreference -ExclusionExtension $eex -ErrorAction Stop
                    $removedEx++
                    [void]$log.AppendLine("[Defender] УБРАНО опасное исключение расширения: $eex")
                } catch {}
            }
        }
        if ($removedEx -eq 0) {
            [void]$log.AppendLine('[Defender] Опасных исключений для майнера не найдено (или уже убраны).')
        }
    } catch {
        [void]$log.AppendLine("[Defender] Ошибка чтения исключений: $($_.Exception.Message)")
    }

    # 5. Удаляем саму папку C:\ProgramData\MicrosoftDrive (со снятием скрытости и прав защиты)
    if ($OnProgress) { & $OnProgress 'Шаг 5/6: Удаляю папку C:\ProgramData\MicrosoftDrive...' }
    $dirRemoved = $false
    if (Test-Path -LiteralPath $targetDir) {
        try {
            # Выводим список файлов внутри перед удалением для отчёта
            $inside = @(Get-ChildItem -LiteralPath $targetDir -Recurse -Force -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName)
            if ($inside.Count -gt 0) {
                [void]$log.AppendLine('[Папка майнера] Содержимое перед удалением:')
                foreach ($f in $inside) { [void]$log.AppendLine("   - $f") }
            }

            # Снимаем защиту прав доступа и атрибуты Hidden/System/ReadOnly
            takeown.exe /F "$targetDir" /R /D Y 2>$null | Out-Null
            icacls.exe "$targetDir" /grant "*S-1-5-32-544:(OI)(CI)F" /T /C /Q 2>$null | Out-Null
            attrib.exe -H -S -R "$targetDir" /S /D 2>$null | Out-Null

            Remove-Item -LiteralPath $targetDir -Recurse -Force -ErrorAction Stop
            $dirRemoved = $true
            [void]$log.AppendLine("[Папка майнера] УСПЕШНО УДАЛЕНА: $targetDir")
        } catch {
            [void]$log.AppendLine("[Папка майнера] Не удалось удалить сразу: $($_.Exception.Message)")
            # Пробуем хотя бы переименовать или добить занятый файл
            try {
                Get-ChildItem -LiteralPath $targetDir -File -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object {
                    try { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop } catch {}
                }
            } catch {}
        }
    } else {
        [void]$log.AppendLine("[Папка майнера] Папка $targetDir уже отсутствует на диске.")
    }

    # 6. Ждём 4 секунды и проверяем, не возродился ли майнер (тест на скрытого сторожа!)
    if ($OnProgress) { & $OnProgress 'Шаг 6/6: Проверяю, не восстановился ли майнер, и запускаю быструю проверку Defender...' }
    Start-Sleep -Seconds 4

    $respawned = $false
    if (Test-Path -LiteralPath $targetDir) { $respawned = $true }
    $stillRunning = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match '(?i)^winwm' })
    if ($stillRunning.Count -gt 0) { $respawned = $true }

    # Также включаем защиту Defender в реальном времени (если была выключена) и запускаем быструю проверку
    try {
        Set-MpPreference -DisableRealtimeMonitoring $false -ErrorAction SilentlyContinue
        Start-MpScan -ScanType QuickScan -AsJob -ErrorAction SilentlyContinue | Out-Null
        [void]$log.AppendLine('[Defender] Запущена фоновая быстрая проверка Windows Defender.')
    } catch {}

    # Сохраняем список ВСЕХ не-Microsoft задач Планировщика (чтобы можно было увидеть стороннего сторожа)
    try {
        $otherTasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.State -ne 'Disabled' -and $_.TaskPath -notlike '\Microsoft\*' })
        if ($otherTasks.Count -gt 0) {
            [void]$log.AppendLine('')
            [void]$log.AppendLine("--- Сторонние активные задачи Планировщика ($($otherTasks.Count)) ---")
            foreach ($ot in $otherTasks) {
                $ap = @()
                foreach ($act in @($ot.Actions)) {
                    if ($null -eq $act) { continue }
                    $ex = if ($act.PSObject.Properties.Name -contains 'Execute') { [string]$act.Execute } else { '' }
                    $ar = if ($act.PSObject.Properties.Name -contains 'Arguments') { [string]$act.Arguments } else { '' }
                    $pair = "$ex $ar".Trim()
                    if ($pair) { $ap += $pair }
                }
                [void]$log.AppendLine("   $($ot.TaskPath)$($ot.TaskName) -> $($ap -join ' ; ')")
            }
        }
    } catch {}

    [void]$log.AppendLine('')
    if ($respawned) {
        [void]$log.AppendLine('ВНИМАНИЕ! Майнер ПОПЫТАЛСЯ ВОЗРОДИТЬСЯ после удаления! Значит, в системе сидит скрытый сторож — обязательно скинь этот лог другу и запусти Dr.Web CureIt! или автономную проверку Defender!')
    } else {
        [void]$log.AppendLine('УСПЕХ! Майнер winwm.scr остановлен, папка удалена и за 4 секунды НЕ восстановилась.')
        [void]$log.AppendLine('Теперь: 1) Перезагрузи компьютер. 2) После перезагрузки снова нажми «Диагностика угроз» и скинь отчёт другу (чтобы убедиться, что он не вернулся после рестарта).')
    }

    return [PSCustomObject]@{
        Success      = (-not $respawned)
        Respawned    = $respawned
        KilledCount  = $killedCount
        RemovedTasks = $removedTasks
        RemovedEx    = $removedEx
        DirRemoved   = $dirRemoved
        LogText      = $log.ToString()
    }
}
