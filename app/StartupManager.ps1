#Requires -Version 5.1
# StartupManager.ps1 — Безопасное управление пользовательской автозагрузкой и тяжёлыми фоновыми программами.

Set-StrictMode -Version Latest

$script:ActiveRunPath  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$script:BackupRunPath  = 'HKCU:\Software\PCHelper_DisabledStartup'
$script:ProtectedRegex = '(?i)(\bSecurityHealth\b|\bWindowsDefender\b|\bDefender\b|\bRadeon\b|\bAMD\b|\bAMDNoiseSuppression\b|\bNVIDIA\b|\bRealtek\b|\bRtkAudUService\b|\bOneDriveSetup\b|\bctfmon\b|\bInputMethod\b)'
$script:SystemProcBan  = @('system', 'idle', 'smss', 'csrss', 'wininit', 'services', 'lsass', 'svchost', 'winlogon', 'explorer', 'dwm', 'taskhostw', 'sihost', 'ctfmon', 'runtimebroker', 'searchhost', 'startmenuexperiencehost', 'shellexperiencehost', 'fontdrvhost', 'conhost', 'msmpeng', 'securityhealthservice', 'audiodg', 'powershell', 'pwsh', 'spoolsv', 'wmiprvse', 'memory compression', 'registry')

function Get-UserStartupItems {
    $list = New-Object System.Collections.ArrayList

    if (Test-Path $script:ActiveRunPath) {
        try {
            $props = Get-ItemProperty -Path $script:ActiveRunPath -ErrorAction Stop
            foreach ($p in $props.PSObject.Properties) {
                if ($p.Name -in @('PSPath', 'PSParentPath', 'PSChildName', 'PSDrive', 'PSProvider')) { continue }
                $val = [string]$p.Value
                $isProtected = ($p.Name -match $script:ProtectedRegex) -or ($val -match $script:ProtectedRegex)
                [void]$list.Add([PSCustomObject]@{
                    Name        = $p.Name
                    Command     = $val
                    Status      = 'Включена'
                    IsEnabled   = $true
                    IsProtected = $isProtected
                    Note        = if ($isProtected) { 'Системная / драйвер (защищена)' } else { 'Можно безопасно отключить' }
                })
            }
        } catch {}
    }

    if (Test-Path $script:BackupRunPath) {
        try {
            $props = Get-ItemProperty -Path $script:BackupRunPath -ErrorAction Stop
            foreach ($p in $props.PSObject.Properties) {
                if ($p.Name -in @('PSPath', 'PSParentPath', 'PSChildName', 'PSDrive', 'PSProvider')) { continue }
                [void]$list.Add([PSCustomObject]@{
                    Name        = $p.Name
                    Command     = [string]$p.Value
                    Status      = 'Отключена'
                    IsEnabled   = $false
                    IsProtected = $false
                    Note        = 'Отключена через Помощник (можно вернуть)'
                })
            }
        } catch {}
    }

    return @($list | Sort-Object @{ Expression = 'IsEnabled'; Descending = $true }, @{ Expression = 'Name'; Descending = $false })
}

function Set-UserStartupItemState {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][bool]$Enable
    )

    if (-not $Enable) {
        $current = Get-ItemProperty -Path $script:ActiveRunPath -Name $Name -ErrorAction Stop
        $val = [string]$current.$Name
        if (($Name -match $script:ProtectedRegex) -or ($val -match $script:ProtectedRegex)) {
            throw "Запись «$Name» защищена как системная или драйвер, чтобы случайно не сломать Windows."
        }
        if (-not (Test-Path $script:BackupRunPath)) {
            New-Item -Path $script:BackupRunPath -Force | Out-Null
        }
        New-ItemProperty -Path $script:BackupRunPath -Name $Name -Value $val -PropertyType String -Force | Out-Null
        Remove-ItemProperty -Path $script:ActiveRunPath -Name $Name -Force -ErrorAction Stop
        return "Отключено из автозагрузки: $Name (сохранено в резерве)."
    } else {
        $saved = Get-ItemProperty -Path $script:BackupRunPath -Name $Name -ErrorAction Stop
        $val = [string]$saved.$Name
        if (-not (Test-Path $script:ActiveRunPath)) {
            New-Item -Path $script:ActiveRunPath -Force | Out-Null
        }
        New-ItemProperty -Path $script:ActiveRunPath -Name $Name -Value $val -PropertyType String -Force | Out-Null
        Remove-ItemProperty -Path $script:BackupRunPath -Name $Name -Force -ErrorAction Stop
        return "Возвращено в автозагрузку: $Name."
    }
}

function Get-HeavyUserApps {
    # Возвращает сгруппированные пользовательские программы, которые сейчас больше всего едят ОЗУ (исключая системные!)
    $groups = Get-Process -ErrorAction SilentlyContinue |
        Where-Object {
            $n = $_.ProcessName.ToLowerInvariant()
            ($script:SystemProcBan -notcontains $n) -and ($_.WorkingSet64 -gt 40MB)
        } |
        Group-Object -Property ProcessName

    $res = New-Object System.Collections.ArrayList
    foreach ($g in $groups) {
        $totalMb = [math]::Round((($g.Group | Measure-Object -Property WorkingSet64 -Sum).Sum) / 1MB, 0)
        if ($totalMb -lt 60) { continue }
        [void]$res.Add([PSCustomObject]@{
            ProcessName = $g.Name
            Instances   = $g.Count
            MemoryMb    = $totalMb
            MemoryText  = "$totalMb МБ"
            Hint        = if ($g.Name -match '(?i)(chrome|msedge|opera|yandex|firefox|brave)') { 'Браузер (сильно ест ОЗУ в игре)' }
                          elseif ($g.Name -match '(?i)(utorrent|qbittorrent|bittorrent|mediaget)') { 'Торрент (грузит диск и сеть)' }
                          elseif ($g.Name -match '(?i)(epicgames|steamwebhelper|battle\.net|eadesktop|ubisoft)') { 'Лаунчер игр (можно закрыть)' }
                          elseif ($g.Name -match '(?i)(wallpaper32|wallpaper64)') { 'Живые обои (едят видеокарту и ОЗУ)' }
                          elseif ($g.Name -match '(?i)(telegram|discord|vk)') { 'Мессенджер' }
                          else { 'Пользовательская программа' }
        })
    }
    return @($res | Sort-Object -Property MemoryMb -Descending | Select-Object -First 15)
}

function Stop-HeavyUserApp {
    param([Parameter(Mandatory = $true)][string]$ProcessName)
    if ($script:SystemProcBan -contains $ProcessName.ToLowerInvariant()) {
        throw "Процесс «$ProcessName» является системным и защищён от закрытия."
    }
    $procs = @(Get-Process -Name $ProcessName -ErrorAction SilentlyContinue)
    if ($procs.Count -eq 0) { return "Программа $ProcessName уже закрыта." }
    $freedMb = [math]::Round((($procs | Measure-Object -Property WorkingSet64 -Sum).Sum) / 1MB, 0)
    $procs | Stop-Process -Force -ErrorAction Stop
    return "Закрыто: $ProcessName (освобождено ~$freedMb МБ ОЗУ)."
}
