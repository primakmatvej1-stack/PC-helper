#Requires -Version 5.1
# DownloadGuard.ps1 — Сторож папки «Загрузки» PC-Helper v7.0.
# Следит СТРОГО за папкой Downloads (не трогает Steam/Epic/игры):
#   1) Потокобезопасный C#-наблюдатель (Created + Renamed) с игнором .crdownload/.part и защитой от дублей.
#   2) Проверка нового опасного файла через официальный Windows Defender (CustomScan).
#   3) Эвристика скриптов (.bat/.ps1/.vbs/.js/.hta), файлов .scr и вложений в .zip-архивах.
#   4) Проверка цифровой подписи (Authenticode) — доверенные подписанные установщики не спамят уведомлениями.
#   5) Подсчёт SHA-256 + ссылка на VirusTotal (70 антивирусов) и опциональный запрос по бесплатному API-ключу.

Set-StrictMode -Version Latest

if (-not ('PCHelper.DownloadWatcher' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;

namespace PCHelper
{
    public sealed class DownloadEventItem
    {
        public string Path { get; set; }
        public DateTime ReadyUtc { get; set; }
        public int Retries { get; set; }
    }

    public sealed class DownloadWatcher : IDisposable
    {
        private FileSystemWatcher _fsw;
        private readonly ConcurrentQueue<DownloadEventItem> _queue = new ConcurrentQueue<DownloadEventItem>();
        private readonly Dictionary<string, DateTime> _recent = new Dictionary<string, DateTime>(StringComparer.OrdinalIgnoreCase);
        private readonly object _lock = new object();

        private static readonly HashSet<string> WatchedExts = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            ".exe", ".msi", ".scr", ".bat", ".cmd", ".vbs", ".vbe",
            ".js", ".jse", ".ps1", ".hta", ".zip", ".rar", ".7z", ".iso"
        };

        private static readonly HashSet<string> TempExts = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            ".crdownload", ".part", ".tmp", ".opdownload", ".download", ".partial"
        };

        public bool IsRunning { get; private set; }
        public string WatchPath { get; private set; }

        public bool Start(string folderPath)
        {
            Stop();
            if (string.IsNullOrWhiteSpace(folderPath) || !Directory.Exists(folderPath))
                return false;

            try
            {
                WatchPath = folderPath;
                _fsw = new FileSystemWatcher(folderPath);
                _fsw.IncludeSubdirectories = false;
                _fsw.NotifyFilter = NotifyFilters.FileName | NotifyFilters.CreationTime | NotifyFilters.LastWrite;
                _fsw.Created += OnFsEvent;
                _fsw.Renamed += OnRenamedEvent;
                _fsw.EnableRaisingEvents = true;
                IsRunning = true;
                return true;
            }
            catch
            {
                Stop();
                return false;
            }
        }

        private void OnFsEvent(object sender, FileSystemEventArgs e)
        {
            EnqueueIfRelevant(e.FullPath);
        }

        private void OnRenamedEvent(object sender, RenamedEventArgs e)
        {
            EnqueueIfRelevant(e.FullPath);
        }

        private void EnqueueIfRelevant(string fullPath)
        {
            if (string.IsNullOrWhiteSpace(fullPath)) return;
            string ext = Path.GetExtension(fullPath);
            if (string.IsNullOrEmpty(ext) || TempExts.Contains(ext) || !WatchedExts.Contains(ext))
                return;

            DateTime now = DateTime.UtcNow;
            lock (_lock)
            {
                DateTime last;
                if (_recent.TryGetValue(fullPath, out last) && (now - last).TotalSeconds < 12)
                    return;

                _recent[fullPath] = now;
                if (_recent.Count > 120)
                {
                    var expired = new List<string>();
                    foreach (var kv in _recent)
                    {
                        if ((now - kv.Value).TotalMinutes > 10) expired.Add(kv.Key);
                    }
                    foreach (var k in expired) _recent.Remove(k);
                }
            }

            _queue.Enqueue(new DownloadEventItem
            {
                Path = fullPath,
                ReadyUtc = now.AddSeconds(2.0),
                Retries = 0
            });
        }

        public void Requeue(DownloadEventItem item, double delaySeconds)
        {
            if (item == null || item.Retries >= 4) return;
            item.Retries++;
            item.ReadyUtc = DateTime.UtcNow.AddSeconds(delaySeconds);
            _queue.Enqueue(item);
        }

        public DownloadEventItem[] DequeueReady()
        {
            var ready = new List<DownloadEventItem>();
            var pending = new List<DownloadEventItem>();
            DateTime now = DateTime.UtcNow;

            DownloadEventItem item;
            while (_queue.TryDequeue(out item))
            {
                if (item.ReadyUtc <= now) ready.Add(item);
                else pending.Add(item);
            }
            foreach (var p in pending) _queue.Enqueue(p);
            return ready.ToArray();
        }

        public void Stop()
        {
            IsRunning = false;
            if (_fsw != null)
            {
                try
                {
                    _fsw.EnableRaisingEvents = false;
                    _fsw.Created -= OnFsEvent;
                    _fsw.Renamed -= OnRenamedEvent;
                    _fsw.Dispose();
                }
                catch { }
                _fsw = null;
            }
        }

        public void Dispose()
        {
            Stop();
        }
    }
}
'@
}

function Get-UserDownloadsFolderPath {
    try {
        $regVal = (Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -Name '{374DE290-123F-4565-9164-39C4925E467B}' -ErrorAction SilentlyContinue).'{374DE290-123F-4565-9164-39C4925E467B}'
        if ($regVal) {
            $expanded = [Environment]::ExpandEnvironmentVariables([string]$regVal)
            if (Test-Path -LiteralPath $expanded -PathType Container) {
                return $expanded
            }
        }
    } catch {}

    $fallback = Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads'
    if (Test-Path -LiteralPath $fallback -PathType Container) {
        return $fallback
    }
    return ''
}

function Test-FileIsLockedForRead {
    param([Parameter(Mandatory = $true)][string]$FilePath)
    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) { return $false }
    $fs = $null
    try {
        $fs = [System.IO.File]::Open($FilePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
        return $false
    } catch {
        return $true
    } finally {
        if ($fs) { $fs.Dispose() }
    }
}

function Get-VirusTotalHashReport {
    param(
        [Parameter(Mandatory = $true)][string]$Sha256,
        [Parameter(Mandatory = $true)][string]$ApiKey
    )

    if ([string]::IsNullOrWhiteSpace($ApiKey) -or [string]::IsNullOrWhiteSpace($Sha256)) {
        return [PSCustomObject]@{ Checked = $false; Found = $false; Malicious = 0; Suspicious = 0; Total = 0; Error = '' }
    }

    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $uri = "https://www.virustotal.com/api/v3/files/$($Sha256.ToLowerInvariant())"
        $headers = @{ 'x-apikey' = $ApiKey.Trim() }
        $resp = Invoke-RestMethod -Uri $uri -Headers $headers -Method Get -TimeoutSec 8 -ErrorAction Stop

        if ($resp -and $resp.data -and $resp.data.attributes -and $resp.data.attributes.last_analysis_stats) {
            $st = $resp.data.attributes.last_analysis_stats
            $mal  = if ($st.PSObject.Properties.Name -contains 'malicious')  { [int]$st.malicious }  else { 0 }
            $susp = if ($st.PSObject.Properties.Name -contains 'suspicious') { [int]$st.suspicious } else { 0 }
            $harm = if ($st.PSObject.Properties.Name -contains 'harmless')   { [int]$st.harmless }   else { 0 }
            $und  = if ($st.PSObject.Properties.Name -contains 'undetected') { [int]$st.undetected } else { 0 }
            $tot  = $mal + $susp + $harm + $und
            if ($tot -le 0) { $tot = 70 }
            return [PSCustomObject]@{
                Checked    = $true
                Found      = $true
                Malicious  = $mal
                Suspicious = $susp
                Total      = $tot
                Error      = ''
            }
        }
        return [PSCustomObject]@{ Checked = $true; Found = $false; Malicious = 0; Suspicious = 0; Total = 0; Error = '' }
    } catch {
        $msg = $_.Exception.Message
        if ($msg -match '404') {
            return [PSCustomObject]@{ Checked = $true; Found = $false; Malicious = 0; Suspicious = 0; Total = 0; Error = 'Файл ещё не известен в базе VirusTotal' }
        }
        return [PSCustomObject]@{ Checked = $false; Found = $false; Malicious = 0; Suspicious = 0; Total = 0; Error = $msg }
    }
}

function Test-SuspiciousScriptContent {
    param([Parameter(Mandatory = $true)][string]$FilePath)

    $hits = New-Object System.Collections.ArrayList
    try {
        $fi = Get-Item -LiteralPath $FilePath -ErrorAction Stop
        if ($fi.Length -gt 512KB) { return @() }
        $text = Get-Content -LiteralPath $FilePath -Raw -ErrorAction Stop
        if ([string]::IsNullOrWhiteSpace($text)) { return @() }

        $rules = @(
            @{ Pattern = '(?i)Add-MpPreference|Set-MpPreference|ExclusionPath|DisableRealtimeMonitoring'; Label = 'пытается отключить или обойти Windows Defender' },
            @{ Pattern = '(?i)xmrig|stratum\+tcp|stratum\+ssl|randomx|moneroocean|minexmr|WinRing0';       Label = 'признаки скрытого майнера криптовалюты' },
            @{ Pattern = '(?i)-enc\b|-EncodedCommand|FromBase64String\(';                                 Label = 'скрытый (зашифрованный Base64) код' },
            @{ Pattern = '(?i)(DownloadString|Invoke-WebRequest|curl|bitsadmin|certutil)[\s\S]{0,120}(iex|Invoke-Expression|Start-Process)'; Label = 'скачивает и сразу запускает код из интернета' },
            @{ Pattern = '(?i)schtasks\s+/create|Register-ScheduledTask|CurrentVersion\\Run';             Label = 'пытается прописаться в скрытый автозапуск' },
            @{ Pattern = '(?i)vssadmin\s+delete\s+shadows|bcdedit\s+/set\s+\{default\}\s+recoveryenabled\s+no'; Label = 'пытается удалить точки восстановления Windows' }
        )

        foreach ($r in $rules) {
            if ($text -match $r.Pattern) {
                [void]$hits.Add($r.Label)
            }
        }
    } catch {}
    return @($hits)
}

function Test-ZipArchiveRisks {
    param([Parameter(Mandatory = $true)][string]$FilePath)

    $findings = New-Object System.Collections.ArrayList
    try {
        $fi = Get-Item -LiteralPath $FilePath -ErrorAction Stop
        if ($fi.Length -gt 60MB) { return @() }
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        $zip = [System.IO.Compression.ZipFile]::OpenRead($FilePath)
        try {
            $execCount = 0
            foreach ($entry in $zip.Entries) {
                $eName = $entry.Name
                if ([string]::IsNullOrWhiteSpace($eName)) { continue }
                if ($eName -match '(?i)\.(pdf|jpg|jpeg|png|txt|doc|docx|mp4)\.(exe|scr|bat|vbs|js|ps1|cmd)$') {
                    [void]$findings.Add("маскировка файла двойным расширением ($eName)")
                } elseif ($eName -match '(?i)(xmrig|winwm\.scr|WinRing0|\.scr$)') {
                    [void]$findings.Add("опасный файл внутри архива ($eName)")
                } elseif ($eName -match '(?i)\.(exe|msi|bat|cmd|vbs|ps1|hta)$') {
                    $execCount++
                }
            }
            if ($execCount -gt 0 -and $findings.Count -eq 0) {
                [void]$findings.Add("внутри архива есть исполняемые файлы ($execCount шт.)")
            }
        } finally {
            $zip.Dispose()
        }
    } catch {}
    return @($findings)
}

function Invoke-DownloadFileInspect {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string]$VirusTotalApiKey = '',
        [switch]$SkipDefenderScan
    )

    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) {
        return [PSCustomObject]@{
            Skipped   = $true
            Reason    = 'Файл уже удалён или перемещён'
            Severity  = 'CLEAN'
            FileName  = [System.IO.Path]::GetFileName($FilePath)
            FilePath  = $FilePath
            Sha256    = ''
            VtUrl     = ''
            Summary   = ''
            Title     = ''
            Timestamp = (Get-Date).ToString('dd.MM HH:mm')
        }
    }

    $fi       = Get-Item -LiteralPath $FilePath -ErrorAction SilentlyContinue
    $fileName = $fi.Name
    $ext      = $fi.Extension.ToLowerInvariant()
    $sizeBytes = if ($fi) { [int64]$fi.Length } else { 0 }

    if ($sizeBytes -le 0) {
        return [PSCustomObject]@{
            Skipped = $true; Reason = 'Пустой файл (0 байт)'; Severity = 'CLEAN'
            FileName = $fileName; FilePath = $FilePath; Sha256 = ''; VtUrl = ''; Summary = ''; Title = ''
            Timestamp = (Get-Date).ToString('dd.MM HH:mm')
        }
    }

    # 1. SHA-256 (для файлов до 250 МБ, чтобы не тормозить SSD на огромных образах)
    $sha256 = ''
    $vtUrl  = ''
    if ($sizeBytes -le 250MB) {
        try {
            $hashObj = Get-FileHash -LiteralPath $FilePath -Algorithm SHA256 -ErrorAction Stop
            $sha256  = $hashObj.Hash.ToLowerInvariant()
            $vtUrl   = "https://www.virustotal.com/gui/file/$sha256"
        } catch {}
    }

    $reasons  = New-Object System.Collections.ArrayList
    $severity = 'CLEAN'  # CLEAN | WARN | THREAT

    # 2. Официальная проверка Windows Defender CustomScan
    $defenderBlocked = $false
    if (-not $SkipDefenderScan) {
        try {
            $beforeTime = (Get-Date).AddSeconds(-2)
            Start-MpScan -ScanType CustomScan -ScanPath $FilePath -ErrorAction SilentlyContinue | Out-Null
            if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) {
                $defenderBlocked = $true
                $severity = 'THREAT'
                [void]$reasons.Add('Windows Defender обнаружил угрозу и убрал файл в карантин!')
            } else {
                $recentThreat = @(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object {
                    $_.InitialDetectionTime -ge $beforeTime -and ($_.Resources -join ' ') -like "*$fileName*"
                })
                if ($recentThreat.Count -gt 0) {
                    $defenderBlocked = $true
                    $severity = 'THREAT'
                    [void]$reasons.Add('Windows Defender пометил файл как вредоносный!')
                }
            }
        } catch {}
    }

    # 3. Проверка по типу файла (скрипты / .scr / .zip / цифровая подпись .exe/.msi)
    $signerName = ''
    if (-not $defenderBlocked -and (Test-Path -LiteralPath $FilePath -PathType Leaf)) {
        if ($ext -eq '.scr') {
            if ($severity -ne 'THREAT') { $severity = 'THREAT' }
            [void]$reasons.Add('расширение .scr из интернета часто маскирует майнеры (как winwm.scr)!')
        }

        if ($ext -in @('.bat', '.cmd', '.ps1', '.vbs', '.vbe', '.js', '.jse', '.hta')) {
            $scriptHits = @(Test-SuspiciousScriptContent -FilePath $FilePath)
            if ($scriptHits.Count -gt 0) {
                $severity = 'THREAT'
                [void]$reasons.Add('опасные команды в скрипте: ' + ($scriptHits -join '; '))
            } else {
                if ($severity -eq 'CLEAN') { $severity = 'WARN' }
                [void]$reasons.Add('скачан исполняемый скрипт — запускай только если точно знаешь источник')
            }
        }

        if ($ext -eq '.zip') {
            $zipRisks = @(Test-ZipArchiveRisks -FilePath $FilePath)
            if ($zipRisks.Count -gt 0) {
                if (($zipRisks -join ' ') -match 'маскировка|опасный файл') {
                    $severity = 'THREAT'
                } elseif ($severity -eq 'CLEAN') {
                    $severity = 'WARN'
                }
                [void]$reasons.Add(($zipRisks -join '; '))
            }
        }

        if ($ext -in @('.exe', '.msi', '.scr')) {
            try {
                $sig = Get-AuthenticodeSignature -LiteralPath $FilePath -ErrorAction SilentlyContinue
                if ($sig -and $sig.Status -eq 'Valid' -and $sig.SignerCertificate) {
                    $subj = [string]$sig.SignerCertificate.Subject
                    if ($subj -match 'CN=([^,]+)') { $signerName = $Matches[1].Trim('"') }
                } elseif ($sig -and $sig.Status -eq 'HashMismatch') {
                    $severity = 'THREAT'
                    [void]$reasons.Add('цифровая подпись повреждена или файл подменён!')
                } else {
                    if ($severity -eq 'CLEAN') { $severity = 'WARN' }
                    [void]$reasons.Add('нет цифровой подписи разработчика')
                }
            } catch {}
        }
    }

    # 4. Опциональная проверка VirusTotal API (если задан ключ и есть хэш)
    $vtText = ''
    if ($sha256 -and -not [string]::IsNullOrWhiteSpace($VirusTotalApiKey) -and ($severity -ne 'CLEAN' -or $ext -in @('.exe', '.msi', '.scr'))) {
        $vt = Get-VirusTotalHashReport -Sha256 $sha256 -ApiKey $VirusTotalApiKey
        if ($vt.Checked -and $vt.Found) {
            $vtText = "VirusTotal: $($vt.Malicious)/$($vt.Total) антивирусов"
            if ($vt.Malicious -ge 2) {
                $severity = 'THREAT'
                [void]$reasons.Add("VirusTotal бьёт тревогу ($($vt.Malicious)/$($vt.Total))!")
            } elseif ($vt.Malicious -eq 1 -or $vt.Suspicious -ge 1) {
                if ($severity -eq 'CLEAN') { $severity = 'WARN' }
                [void]$reasons.Add("VirusTotal: $($vt.Malicious) угроз / $($vt.Suspicious) подозр.")
            } elseif ($vt.Malicious -eq 0 -and $severity -eq 'WARN' -and $ext -in @('.exe', '.msi')) {
                # Неподписанный, но чистый 0/70 по VirusTotal — всё равно сообщаем мягко
                [void]$reasons.Add("VirusTotal чист (0/$($vt.Total))")
            }
        }
    }

    $title = switch ($severity) {
        'THREAT' { 'ОПАСНЫЙ ФАЙЛ В ЗАГРУЗКАХ!' }
        'WARN'   { 'Сторож Загрузок — проверь файл' }
        default  { 'Загрузка безопасна' }
    }

    $reasonLine = if ($reasons.Count -gt 0) { ($reasons -join '. ') } elseif ($signerName) { "Подписан: $signerName. Defender: чисто." } else { 'Defender: чисто.' }
    $summary = switch ($severity) {
        'THREAT' { "$fileName — $reasonLine НЕ ЗАПУСКАЙ! Кликни сюда для проверки в VirusTotal." }
        'WARN'   { "$fileName — $reasonLine Кликни сюда, чтобы открыть VirusTotal (70 антивирусов)." }
        default  { "$fileName — $reasonLine" }
    }

    return [PSCustomObject]@{
        Skipped    = $false
        Severity   = $severity
        FileName   = $fileName
        FilePath   = $FilePath
        Sha256     = $sha256
        VtUrl      = $vtUrl
        VtText     = $vtText
        Signer     = $signerName
        Title      = $title
        Summary    = $summary
        Reasons    = $reasonLine
        Timestamp  = (Get-Date).ToString('dd.MM HH:mm')
    }
}

function Save-DownloadGuardLogEntry {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)]$InspectResult
    )
    if ($InspectResult.Skipped) { return }
    try {
        $logPath = Join-Path $RootDir 'download_guard_log.json'
        $items = New-Object System.Collections.ArrayList
        if (Test-Path -LiteralPath $logPath) {
            $old = Get-Content -LiteralPath $logPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($o in @($old)) { if ($o) { [void]$items.Add($o) } }
        }
        $entry = [PSCustomObject]@{
            Timestamp = $InspectResult.Timestamp
            Severity  = $InspectResult.Severity
            FileName  = $InspectResult.FileName
            Reasons   = $InspectResult.Reasons
            VtUrl     = $InspectResult.VtUrl
            Sha256    = $InspectResult.Sha256
        }
        $items.Insert(0, $entry)
        while ($items.Count -gt 25) { $items.RemoveAt($items.Count - 1) }
        $json = @($items) | ConvertTo-Json -Depth 4
        [System.IO.File]::WriteAllText($logPath, $json, [System.Text.UTF8Encoding]::new($false))
    } catch {}
}

function Get-DownloadGuardLogEntries {
    param([Parameter(Mandatory = $true)][string]$RootDir)
    $paths = New-Object System.Collections.ArrayList
    if (Test-Path -LiteralPath 'C:\PC-Helper\download_guard_log.json') { [void]$paths.Add('C:\PC-Helper\download_guard_log.json') }
    $localLog = Join-Path $RootDir 'download_guard_log.json'
    if (($paths -notcontains $localLog) -and (Test-Path -LiteralPath $localLog)) { [void]$paths.Add($localLog) }

    foreach ($p in $paths) {
        try {
            $raw = Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($raw) { return @($raw) }
        } catch {}
    }
    return @()
}
