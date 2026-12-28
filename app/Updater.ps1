#Requires -Version 5.1
# Updater.ps1 — Безопасное автообновление PC-Helper напрямую с GitHub (по 1 кнопке).

Set-StrictMode -Version Latest

function Enable-Tls12Safe {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch {}
}

function Get-LocalAppVersion {
    param([string]$RootDir)
    $vPath = Join-Path $RootDir 'version.json'
    if (Test-Path -LiteralPath $vPath -PathType Leaf) {
        try {
            $obj = Get-Content -LiteralPath $vPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($obj -and $obj.version) { return [string]$obj.version }
        } catch {}
    }
    return '6.2'
}

function Get-UpdateRepoConfig {
    param([string]$AppDir)
    $cfgPath = Join-Path $AppDir 'update_repo.json'
    if (Test-Path -LiteralPath $cfgPath -PathType Leaf) {
        try {
            $obj = Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($obj -and $obj.owner -and $obj.repo) {
                $branch = if ($obj.branch) { [string]$obj.branch } else { 'main' }
                return [PSCustomObject]@{
                    Configured = $true
                    Owner      = ([string]$obj.owner).Trim()
                    Repo       = ([string]$obj.repo).Trim()
                    Branch     = $branch.Trim()
                }
            }
        } catch {}
    }
    return [PSCustomObject]@{ Configured = $false; Owner = ''; Repo = ''; Branch = 'main' }
}

function Test-VersionIsNewer {
    param([string]$RemoteVer, [string]$LocalVer)
    try {
        $rParts = @($RemoteVer.Trim() -split '\.' | ForEach-Object { [int]$_ })
        $lParts = @($LocalVer.Trim() -split '\.' | ForEach-Object { [int]$_ })
        $maxLen = [math]::Max($rParts.Count, $lParts.Count)
        for ($i = 0; $i -lt $maxLen; $i++) {
            $rv = if ($i -lt $rParts.Count) { $rParts[$i] } else { 0 }
            $lv = if ($i -lt $lParts.Count) { $lParts[$i] } else { 0 }
            if ($rv -gt $lv) { return $true }
            if ($rv -lt $lv) { return $false }
        }
        return $false
    } catch {
        return ($RemoteVer.Trim() -ne $LocalVer.Trim())
    }
}

function Check-GitHubUpdate {
    param(
        [string]$AppDir,
        [string]$RootDir
    )
    $localVer = Get-LocalAppVersion -RootDir $RootDir
    $cfg = Get-UpdateRepoConfig -AppDir $AppDir
    if (-not $cfg.Configured) {
        return [PSCustomObject]@{
            Ok           = $false
            HasUpdate    = $false
            LocalVersion = $localVer
            RemoteVersion = ''
            Notes        = ''
            Message      = 'Адрес GitHub-репозитория ещё не настроен в app\update_repo.json.'
        }
    }

    Enable-Tls12Safe
    $verUrl = "https://raw.githubusercontent.com/$($cfg.Owner)/$($cfg.Repo)/$($cfg.Branch)/version.json?nocache=$(Get-Date -Format 'yyyyMMddHHmmss')"
    try {
        $resp = Invoke-RestMethod -Uri $verUrl -TimeoutSec 15 -ErrorAction Stop
        $remoteVer = if ($resp -and $resp.version) { [string]$resp.version } else { '' }
        $notes     = if ($resp -and $resp.notes) { [string]$resp.notes } else { '' }
        if (-not $remoteVer) {
            throw 'В удалённом version.json отсутствует поле version.'
        }
        $isNewer = Test-VersionIsNewer -RemoteVer $remoteVer -LocalVer $localVer
        return [PSCustomObject]@{
            Ok            = $true
            HasUpdate     = $isNewer
            LocalVersion  = $localVer
            RemoteVersion = $remoteVer
            Notes         = $notes
            ZipUrl        = "https://github.com/$($cfg.Owner)/$($cfg.Repo)/archive/refs/heads/$($cfg.Branch).zip"
            Message       = if ($isNewer) { "Доступна новая версия v$remoteVer (сейчас v$localVer)!" } else { "У тебя уже самая свежая версия v$localVer." }
        }
    } catch {
        return [PSCustomObject]@{
            Ok            = $false
            HasUpdate     = $false
            LocalVersion  = $localVer
            RemoteVersion = ''
            Notes         = ''
            Message       = "Не удалось проверить обновления на GitHub: $($_.Exception.Message)"
        }
    }
}

function Invoke-GitHubSelfUpdate {
    param(
        [string]$AppDir,
        [string]$RootDir,
        [scriptblock]$OnProgress
    )

    if ($OnProgress) { & $OnProgress 'Проверяю свежую версию на GitHub...' }
    $check = Check-GitHubUpdate -AppDir $AppDir -RootDir $RootDir
    if (-not $check.Ok) {
        return [PSCustomObject]@{ Success = $false; Updated = $false; Message = $check.Message }
    }

    Enable-Tls12Safe
    $stageDir = Join-Path $env:TEMP ('PCHelper_Update_' + [guid]::NewGuid().ToString('N'))
    $zipFile  = Join-Path $stageDir 'update.zip'
    $extDir   = Join-Path $stageDir 'extracted'

    try {
        New-Item -Path $extDir -ItemType Directory -Force | Out-Null
        if ($OnProgress) { & $OnProgress "Скачиваю обновление v$($check.RemoteVersion) с GitHub..." }
        Invoke-WebRequest -Uri $check.ZipUrl -OutFile $zipFile -UseBasicParsing -TimeoutSec 30 -ErrorAction Stop

        if ($OnProgress) { & $OnProgress 'Распаковываю свежие файлы...' }
        Expand-Archive -Path $zipFile -DestinationPath $extDir -Force -ErrorAction Stop

        # В архиве GitHub всегда одна корневая папка <repo>-<branch>\
        $innerRoot = Get-ChildItem -LiteralPath $extDir -Directory | Select-Object -First 1
        if (-not $innerRoot -or -not (Test-Path -LiteralPath (Join-Path $innerRoot.FullName 'app\Main.ps1'))) {
            throw 'В скачанном архиве не найдена структура PC-Helper (app\Main.ps1).'
        }

        if ($OnProgress) { & $OnProgress 'Останавливаю фоновый агент и обновляю файлы...' }
        # Останавливаем TrayGuard, чтобы файлы не были заняты
        $hadTray = $false
        try {
            $trayProcs = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
                Where-Object { $_.CommandLine -like '*TrayGuard.ps1*' })
            if ($trayProcs.Count -gt 0) {
                $hadTray = $true
                foreach ($tp in $trayProcs) { Stop-Process -Id ([int]$tp.ProcessId) -Force -ErrorAction SilentlyContinue }
                Start-Sleep -Milliseconds 400
            }
        } catch {}

        # Обновляем и текущую папку, и постоянную C:\PC-Helper (если установлена!)
        $targets = New-Object System.Collections.ArrayList
        [void]$targets.Add($RootDir)
        if ((Test-Path -LiteralPath 'C:\PC-Helper\app') -and ($RootDir.TrimEnd('\').ToLowerInvariant() -ne 'c:\pc-helper')) {
            [void]$targets.Add('C:\PC-Helper')
        }

        foreach ($dst in $targets) {
            $dstApp = Join-Path $dst 'app'
            if (-not (Test-Path -LiteralPath $dstApp)) { New-Item -Path $dstApp -ItemType Directory -Force | Out-Null }
            foreach ($topFile in @('PC-Helper.bat', 'README.txt', 'version.json')) {
                $sf = Join-Path $innerRoot.FullName $topFile
                if (Test-Path -LiteralPath $sf) {
                    Copy-Item -LiteralPath $sf -Destination (Join-Path $dst $topFile) -Force -ErrorAction Stop
                }
            }
            Copy-Item -Path (Join-Path $innerRoot.FullName 'app\*') -Destination $dstApp -Recurse -Force -ErrorAction Stop
        }

        # Перезапускаем TrayGuard, если авто-режим установлен или был запущен
        $installedTray = 'C:\PC-Helper\app\TrayGuard.ps1'
        if ($hadTray -or (Test-Path -LiteralPath $installedTray)) {
            $trayToRun = if (Test-Path -LiteralPath $installedTray) { $installedTray } else { Join-Path $RootDir 'app\TrayGuard.ps1' }
            if (Test-Path -LiteralPath $trayToRun) {
                Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-STA', '-File', "`"$trayToRun`"")
            }
        }

        return [PSCustomObject]@{
            Success       = $true
            Updated       = $true
            RemoteVersion = $check.RemoteVersion
            Notes         = $check.Notes
            Message       = "Обновлено до версии v$($check.RemoteVersion)! $($check.Notes)"
        }
    } catch {
        return [PSCustomObject]@{
            Success = $false
            Updated = $false
            Message = "Ошибка при обновлении: $($_.Exception.Message)"
        }
    } finally {
        Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
