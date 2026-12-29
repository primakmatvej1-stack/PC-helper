#Requires -Version 5.1
# GameProfiles.ps1 — Управление списком игр, разбор ярлыков (.lnk) и умный авто-подбор
# профиля мощности (Max / Quiet / Light) под любую добавленную игру.

Set-StrictMode -Version Latest

function Get-ActiveGuardConfigPath {
    param([string]$RootDir)
    if (Test-Path -LiteralPath 'C:\PC-Helper\app\TrayGuard.ps1') {
        return 'C:\PC-Helper\guard_config.json'
    }
    return (Join-Path $RootDir 'guard_config.json')
}

function Get-DefaultGameList {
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

function Get-ProfileDisplayName {
    param([string]$ProfileCode)
    switch ($ProfileCode) {
        'Max'   { return 'Максимум (100% мощь)' }
        'Quiet' { return 'Средний (Тихий игровой)' }
        'Light' { return 'Лёгкий игровой' }
        'Off'   { return 'Выключен' }
        default { return $ProfileCode }
    }
}

function Resolve-GameFileSelection {
    param([Parameter(Mandatory = $true)][string]$SelectedPath)

    $ext = [System.IO.Path]::GetExtension($SelectedPath).ToLowerInvariant()
    $targetExe = $SelectedPath
    $niceName  = [System.IO.Path]::GetFileNameWithoutExtension($SelectedPath)

    if ($ext -eq '.lnk') {
        try {
            $wsh = New-Object -ComObject WScript.Shell
            $sc  = $wsh.CreateShortcut($SelectedPath)
            if ($sc.TargetPath) { $targetExe = [string]$sc.TargetPath }
            [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($wsh)
        } catch {}
    }

    $procName = [System.IO.Path]::GetFileNameWithoutExtension($targetExe)
    $folder   = if ($targetExe -and (Test-Path -LiteralPath $targetExe -PathType Leaf)) { Split-Path -Parent $targetExe } else { '' }

    return [PSCustomObject]@{
        Name        = $niceName
        ProcessName = $procName
        ExePath     = $targetExe
        FolderPath  = $folder
    }
}

function Get-AutoRecommendedGameProfile {
    param(
        [string]$GameName = '',
        [string]$ProcessName = '',
        [string]$ExePath = ''
    )

    $haystack = "$GameName $ProcessName $ExePath".ToLowerInvariant()

    # 1. Тяжёлые 3D / AAA / соревновательные шутеры -> Максимум (100% мощь)
    $heavyRegex = '(?i)(gta5|gta\s*v|majestic|ragemp|altv|cyberpunk|rdr2|red\s*dead|rustclient|\brust\b|tarkov|escapefromtarkov|warzone|cod|modern\s*warfare|battlefield|bf2042|bf1|bfv|pubg|tslgame|fortnite|apex|r5apex|\bcs2\b|counter-strike|stalker|hogwarts|eldenring|dayz|metro|witcher|forza|beamng|squad|arma|assassin|farcry|dyinglight|resident\s*evil|helldivers|marvelrivals|thefinals|starfield|alanwake|lastofus|godofwar|spider-man)'
    if ($haystack -match $heavyRegex) {
        return [PSCustomObject]@{ Profile = 'Max'; Reason = 'тяжёлая 3D/онлайн-игра — нужна полная мощь' }
    }

    # 2. Лёгкие / инди / казуальные игры -> Лёгкий игровой (тихо, но плавно)
    $lightRegex = '(?i)(roblox|terraria|among\s*us|stardew|brawlhalla|hollow\s*knight|undertale|geometry\s*dash|\bosu\b|factorio|rimworld|dontstarve|isaac|fallguys|cuphead|celeste|buckshot|papersplease|balatro|vampire\s*survivors|brotato|ultrakill|people\s*playground|pvz|plants\s*vs|zuma|minesweeper|teardown|unturned)'
    if ($haystack -match $lightRegex) {
        return [PSCustomObject]@{ Profile = 'Light'; Reason = 'лёгкая игра — хватит тихого игрового профиля' }
    }

    # 3. Средние онлайн-игры -> Средний (Тихий игровой)
    $midRegex = '(?i)(deadbydaylight|dead\s*by\s*daylight|dbd|dota2|dota|valorant|league\s*of\s*legends|worldoftanks|wot|lesta|warthunder|aces|phasmophobia|lethal\s*company|forest|left4dead|l4d2|rocketleague|overwatch|rainbowsix|genshin|honkai|zenless|palworld|minecraft|javaw|seaofthieves|valheim|garrysmod|gmod|hl2|samp|crmp|wotblitz|crossout|warface|stalcraft|subnautica|repo|content\s*warning)'
    if ($haystack -match $midRegex) {
        return [PSCustomObject]@{ Profile = 'Quiet'; Reason = 'средняя игра — тихий игровой режим без лишнего шума' }
    }

    # 4. Если игра не в списке — оцениваем размер её папки на диске (быстро, верхние 2 уровня)
    if ($ExePath -and (Test-Path -LiteralPath $ExePath -PathType Leaf)) {
        try {
            $dir = Split-Path -Parent $ExePath
            # Часто .exe лежит в подпапке вроде Binaries\Win64 — поднимаемся, если имя папки служебное
            if ($dir -match '(?i)\\(win64|win32|binaries|bin|x64)$') {
                $parent = Split-Path -Parent $dir
                if ($parent -and (Test-Path -LiteralPath $parent)) { $dir = $parent }
                if ($dir -match '(?i)\\binaries$') {
                    $parent2 = Split-Path -Parent $dir
                    if ($parent2 -and (Test-Path -LiteralPath $parent2)) { $dir = $parent2 }
                }
            }
            $sizeBytes = (Get-ChildItem -LiteralPath $dir -File -Recurse -ErrorAction SilentlyContinue |
                Select-Object -First 2500 | Measure-Object -Property Length -Sum).Sum
            if ($null -ne $sizeBytes) {
                $gb = [math]::Round($sizeBytes / 1GB, 1)
                if ($gb -ge 25) {
                    return [PSCustomObject]@{ Profile = 'Max'; Reason = "крупная игра (~$gb ГБ) — выбран максимум" }
                } elseif ($gb -ge 4) {
                    return [PSCustomObject]@{ Profile = 'Quiet'; Reason = "средний размер (~$gb ГБ) — тихий игровой" }
                } else {
                    return [PSCustomObject]@{ Profile = 'Light'; Reason = "компактная игра (~$gb ГБ) — лёгкий тихий" }
                }
            }
        } catch {}
    }

    return [PSCustomObject]@{ Profile = 'Quiet'; Reason = 'универсальный тихий игровой профиль по умолчанию' }
}

function Load-GameProfilesConfig {
    param([string]$RootDir)
    $path = Get-ActiveGuardConfigPath -RootDir $RootDir
    $night     = $false
    $autoNight = $true
    $games     = Get-DefaultGameList
    $dlGuard   = $true
    $vtKey     = ''
    if (Test-Path -LiteralPath $path) {
        try {
            $obj = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($null -ne $obj) {
                if ($obj.PSObject.Properties.Name -contains 'NightQuietMode') { $night = [bool]$obj.NightQuietMode }
                if ($obj.PSObject.Properties.Name -contains 'AutoNightSchedule') { $autoNight = [bool]$obj.AutoNightSchedule }
                if ($obj.PSObject.Properties.Name -contains 'DownloadGuardEnabled') { $dlGuard = [bool]$obj.DownloadGuardEnabled }
                if ($obj.PSObject.Properties.Name -contains 'VirusTotalApiKey' -and $obj.VirusTotalApiKey) { $vtKey = [string]$obj.VirusTotalApiKey }
                if ($obj.PSObject.Properties.Name -contains 'Games' -and $obj.Games) {
                    $loaded = @($obj.Games)
                    if ($loaded.Count -gt 0) { $games = $loaded }
                }
            }
        } catch {}
    }
    return [PSCustomObject]@{
        ConfigPath           = $path
        NightQuietMode       = $night
        AutoNightSchedule    = $autoNight
        DownloadGuardEnabled = $dlGuard
        VirusTotalApiKey     = $vtKey
        Games                = @($games)
    }
}

function Save-GameProfilesConfig {
    param(
        [string]$RootDir,
        [bool]$NightQuietMode,
        [array]$Games,
        [bool]$AutoNightSchedule,
        [bool]$DownloadGuardEnabled,
        [string]$VirusTotalApiKey
    )
    $existing       = Load-GameProfilesConfig -RootDir $RootDir
    $finalAutoNight = if ($PSBoundParameters.ContainsKey('AutoNightSchedule'))    { [bool]$AutoNightSchedule }    else { [bool]$existing.AutoNightSchedule }
    $finalDlGuard   = if ($PSBoundParameters.ContainsKey('DownloadGuardEnabled')) { [bool]$DownloadGuardEnabled } else { [bool]$existing.DownloadGuardEnabled }
    $finalVtKey     = if ($PSBoundParameters.ContainsKey('VirusTotalApiKey'))     { $VirusTotalApiKey.Trim() }    else { [string]$existing.VirusTotalApiKey }

    $payload = [PSCustomObject]@{
        NightQuietMode       = $NightQuietMode
        AutoNightSchedule    = $finalAutoNight
        DownloadGuardEnabled = $finalDlGuard
        VirusTotalApiKey     = $finalVtKey
        Games                = @($Games)
    }
    $json = $payload | ConvertTo-Json -Depth 6

    $paths = New-Object System.Collections.ArrayList
    [void]$paths.Add((Get-ActiveGuardConfigPath -RootDir $RootDir))
    $localCfg = Join-Path $RootDir 'guard_config.json'
    if ($paths -notcontains $localCfg) { [void]$paths.Add($localCfg) }

    foreach ($p in $paths) {
        $dir = Split-Path -Parent $p
        if (Test-Path -LiteralPath $dir) {
            [System.IO.File]::WriteAllText($p, $json, [System.Text.UTF8Encoding]::new($false))
        }
    }
}

function Convert-GamesForGrid {
    param([array]$Games)
    $list = New-Object System.Collections.ArrayList
    foreach ($g in $Games) {
        [void]$list.Add([PSCustomObject]@{
            Id          = $g.Id
            Name        = $g.Name
            Profile     = $g.Profile
            ProfileText = Get-ProfileDisplayName -ProfileCode $g.Profile
            ProcText    = (@($g.Processes) -join ', ')
            Processes   = @($g.Processes)
        })
    }
    return @($list)
}

# Умный авто-детектор ЛЮБЫХ новых игр (строго игнорирует браузеры, Discord, Telegram, лаунчеры и Windows!)
$script:NonGameProcRegex = '(?i)^(explorer|browser|chrome|msedge|opera|firefox|brave|vivaldi|yandex|discord|telegram|whatsapp|skype|zoom|teams|steam|steamwebhelper|steamservice|epicgameslauncher|eosoverlayrenderer|eadesktop|ealaucher|upc|ubisoftconnect|battle\.net|riotclient|lgc|wgc|majestic\s*launcher|launcher|updater|uninstall|setup|install|crashhandler|crashreporter|obs64|obs32|medal|nvidia|radeonsoftware|amdrsserv|powershell|pwsh|cmd|conhost|code|devenv|antigravity|notepad|winrar|7zfm|qbittorrent|utorrent|mediaget|spotify|dotify|vlc|mpc-hc|photoshop|blender|taskmgr|mmc|regedit|systemsettings|applicationframehost|searchhost|searchapp|shellexperiencehost|textinputhost|lockapp|dwm|svchost)$'
$script:GameLibraryPathRegex = '(?i)\\(steamapps\\common|epic games|games|riot games|gog games|gog galaxy\\games|ubisoft game launcher\\games|ea games|origin games|xboxgames|battlenet|lesta\\games|wargaming\.net|ragemp|altv|roblox\\versions)\\'
$script:KnownGameProcRegex = '(?i)(gta5|ragemp_v|altv|dyinglightgame|dyinglight|cyberpunk|rdr2|rustclient|escapefromtarkov|cod|bf2042|bf1|bfv|tslgame|fortniteclient|r5apex|^cs2$|stalker|hogwartslegacy|eldenring|dayz|metro|witcher3|forza|beamng|squadgame|arma3|deadbydaylight|^dota2$|valorant|league\s*of\s*legends|worldoftanks|aces|phasmophobia|lethal\s*company|sonsoftheforest|left4dead|rocketleague|overwatch|rainbowsix|genshinimpact|starrail|palworld|javaw|sotgame|valheim|gmod|robloxplayerbeta|terraria|among\s*us|stardew\s*valley|brawlhalla|hollow_knight|geometrydash|^osu!$|factorio|rimworld|fallguys|cuphead|buckshot|balatro|ultrakill|unturned|warface|stalcraft|subnautica|crossout)'

function Test-IsProcessExcludedFromAutoGame {
    param([string]$ProcessName, [string]$ExePath)
    if ([string]::IsNullOrWhiteSpace($ProcessName)) { return $true }
    if ($ProcessName -match $script:NonGameProcRegex) { return $true }
    if ($ProcessName -match '(?i)(launcher|updater|helper|overlay|crash|setup|install|unins|browser|service|agent|redist|vcredist|dxsetup|anticheat|easyanticheat|battleye|vanguard)') {
        return $true
    }
    if ($ExePath -and ($ExePath -match '(?i)^[A-Za-z]:\\(Windows|ProgramData\\Microsoft|Program Files\\Common Files|Program Files \(x86\)\\Common Files)\\')) {
        return $true
    }
    return $false
}

function Find-AutoDetectedUnknownGame {
    param(
        [hashtable]$PidCache,
        [string[]]$DisabledProcNames = @()
    )

    $candidates = @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
        $_.MainWindowHandle -ne [IntPtr]::Zero -and $_.WorkingSet64 -gt 140MB
    })

    foreach ($proc in $candidates) {
        $pName = $proc.ProcessName
        $pLower = $pName.ToLowerInvariant()
        if ($DisabledProcNames -contains $pLower) { continue }

        $procId = [int]$proc.Id
        if ($PidCache -and $PidCache.ContainsKey($procId)) {
            $cached = $PidCache[$procId]
            if ($null -ne $cached) { return $cached }
            continue
        }

        $exePath = ''
        try {
            if ($proc.MainModule -and $proc.MainModule.FileName) {
                $exePath = [string]$proc.MainModule.FileName
            }
        } catch {}

        if (Test-IsProcessExcludedFromAutoGame -ProcessName $pName -ExePath $exePath) {
            if ($PidCache) { $PidCache[$procId] = $null }
            continue
        }

        $inGameLib = ($exePath -and ($exePath -match $script:GameLibraryPathRegex))
        $isKnown   = ($pName -match $script:KnownGameProcRegex)

        if ($inGameLib -or $isKnown) {
            $niceTitle = if ($proc.MainWindowTitle -and $proc.MainWindowTitle.Length -le 32) {
                $proc.MainWindowTitle.Trim()
            } else {
                $pName
            }
            $rec = Get-AutoRecommendedGameProfile -GameName $niceTitle -ProcessName $pName -ExePath $exePath
            $detected = [PSCustomObject]@{
                Id        = "Auto_$procId"
                Name      = $niceTitle
                Processes = @($pName)
                Profile   = $rec.Profile
                IsAuto    = $true
            }
            if ($PidCache) { $PidCache[$procId] = $detected }
            return $detected
        }

        if ($PidCache) { $PidCache[$procId] = $null }
    }
    return $null
}
