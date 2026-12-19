# Tonytheboi Auto Screenshare by tonytheboi (github.com/tonytheboi/Tonytheboi-Auto-SS-Tool, commit cc60349).
# Hosted copy: scripts load from this repo, and downloaded programs are pinned to reviewed versions.
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Tonytheboi Auto Screenshare must be run as Administrator.' -ForegroundColor Red
    Read-Host 'Press Enter to exit'
    return
}

# ------------------------------ settings -----------------------------
$Script:Version   = '1.6'
$Script:ToolDir   = Join-Path $env:ProgramData 'TonytheboiAutoSS'
$Script:RecentHrs = 24          # "recent" window for most checks

# External tools.
# Scripts only: every tool is a reviewed PowerShell script loaded from this repo. No .exe files are downloaded.
$Script:Repo = 'https://raw.githubusercontent.com/Amanwastaken/screensharing/main'
$Script:Url = @{
    Services       = "$Script:Repo/Services.ps1"
    ModAnalyzer    = "$Script:Repo/YarpsModAnalyzer.ps1"
    HabibiAnalyzer = "$Script:Repo/HabibiModAnalyzer.ps1"
    Doomsday       = "$Script:Repo/DoomsdayFinder.ps1"
    ShellSearch    = "$Script:Repo/ShellSearch.ps1"
    Schedules      = "$Script:Repo/SchedulesV2.ps1"
    ServiceEnabler = "$Script:Repo/Service-Enabler.ps1"
    PrefetchCheck  = "$Script:Repo/RedLotusPrefetchIntegrityAnalyzer.ps1"
    BamScript      = "$Script:Repo/bamparser.ps1"
}

# Name keywords that get a file/process flagged for a closer look (case-insensitive).
# A match is a lead, not proof - always check what it actually is.
$Script:CheatWords = @(
    'vape','slinky','whiteout','doomsday','ravenb','raven-b','liquidbounce','wurst','meteor-client',
    'aristois','novoline','rusherhack','future-client','konas','phobos','sigma5','entropy-client',
    'autoclick','auto-click','clicker','injector','inject','xenos','kdmapper','manualmap',
    'cleaner','privazer','bleachbit','ccleaner','usnjrnl','prefetchclean','hider','bypass','spoofer',
    # Cheat clients
    'prestige','thunderhack','bleachhack','kamiblue','lambdaclient','salhack','impactclient','inertia',
    'astolfo','riseclient','nursultan','celestialclient','expensiveclient','minced','akrien','wexside',
    'wildclient','pandaware','gamesense','pyroclient','3arthh4ck','boze','exhibition',
    # Ghost / crystal PvP clients
    'argonclient','kryptonclient','dripclient','driplite','koid','breezeclient','itami',
    # Autoclickers and macros
    '198macro','jitterclick','dragclick','macrorecorder','tinytask','pulover','jitbit','autohotkey',
    # Injectors and memory tools
    'cheatengine','extremeinjector','ghinjector','recaf',
    # Hiders
    'hidetoolz','processhider'
)

# Known-harmless names that contain a cheat word (Medal's capture helper, etc.)
$Script:BenignNames = '(?i)inject-helper(32|64)?(-v\d+)?\.exe|medal-hook|discordhookhelper|overlayinjector|nvidia'

# Folders where jars are expected (game, launchers, Java installs)
$Script:KnownJarDirs = '(?i)\\\.minecraft\\|\\minecraft\\|\\\.lunarclient\\|\\lunarclient|\\badlion|\\\.feather|\\feather|\\prismlauncher\\|\\multimc|\\polymc|\\modrinthapp\\|\\curseforge\\|\\\.tlauncher|\\tlauncher|\\atlauncher|\\gdlauncher|\\salwyrr|\\labymod|\\java\\|\\jdk|\\jre|\\eclipse adoptium|\\zulu|\\microsoft\.4297127d64ec6|\\program files\\'

# Lines in PowerShell history that come from SS tools themselves (ignored)
$Script:SSUrls = '(?i)Amanwastaken/screensharing|praiselily|YarpLetapStan|Lafferrr|p1aegg|Orbdiff|SSTool|Tonytheboi|spokwn|nirsoft'

# ------------------------------ native helpers -----------------------
if (-not ('SSNative' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class SSNative {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern uint QueryDosDevice(string lpDeviceName, StringBuilder lpTargetPath, int ucchMax);
    [DllImport("ntdll.dll")]
    public static extern uint RtlGetCompressionWorkSpaceSize(ushort format, out uint bufferWorkspaceSize, out uint fragmentWorkspaceSize);
    [DllImport("ntdll.dll")]
    public static extern uint RtlDecompressBufferEx(ushort format, byte[] uncompressed, int uncompressedSize, byte[] compressed, int compressedSize, out int finalSize, byte[] workspace);
}
'@
}

# Map \Device\HarddiskVolumeN -> C:  and volume serial -> C:
$Script:DevMap = @{}
foreach ($d in [IO.DriveInfo]::GetDrives()) {
    $letter = $d.Name.TrimEnd('\')
    $sb = New-Object Text.StringBuilder 1024
    if ([SSNative]::QueryDosDevice($letter, $sb, 1024) -gt 0) { $Script:DevMap[$sb.ToString().ToUpper()] = $letter }
}
$Script:SerialMap = @{}
foreach ($ld in Get-CimInstance Win32_LogicalDisk) {
    if ($ld.VolumeSerialNumber) { $Script:SerialMap[$ld.VolumeSerialNumber.ToUpper()] = $ld.DeviceID }
}

function Convert-DevicePath([string]$p) {
    if (-not $p) { return $p }
    $up = $p.ToUpper()
    foreach ($k in $Script:DevMap.Keys) {
        if ($up.StartsWith($k + '\')) { return $Script:DevMap[$k] + $p.Substring($k.Length) }
    }
    $m = [regex]::Match($p, '^\\VOLUME\{[0-9A-Fa-f]+-([0-9A-Fa-f]{8})\}', 'IgnoreCase')
    if ($m.Success -and $Script:SerialMap.ContainsKey($m.Groups[1].Value.ToUpper())) {
        return $Script:SerialMap[$m.Groups[1].Value.ToUpper()] + $p.Substring($m.Length)
    }
    return $p
}

function Test-CheatWord([string]$text) {
    if (-not $text) { return $null }
    if ($text -match $Script:BenignNames) { return $null }
    $t = $text.ToLower()
    foreach ($w in $Script:CheatWords) { if ($t.Contains($w)) { return $w } }
    return $null
}

function Test-OddPath([string]$path) {
    return ($path -match '(?i)\\temp\\|\\tmp\\|\\downloads\\|\\desktop\\|\\appdata\\local\\temp|\\\$recycle\.bin\\') -or
           ($path -match '^[A-Za-z]:' -and $path.Substring(0,2).ToUpper() -ne $env:SystemDrive.ToUpper() -and
            ([IO.DriveInfo]::new($path.Substring(0,2))).DriveType -eq 'Removable')
}

# Modrinth App extracts its own agent (theseus.jar, used for Quick Play) to
# %TEMP%\.tmpXXXX\ on every launch. Returns 'ok' if the jar is genuinely that
# agent, 'tampered' if it uses the name/manifest but carries other classes,
# or $null if it isn't a theseus jar at all.
function Test-ModrinthAgent([string]$jarPath) {
    if ($jarPath -notmatch '(?i)\\theseus\.jar$' -or -not (Test-Path -LiteralPath $jarPath)) { return $null }
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [IO.Compression.ZipFile]::OpenRead($jarPath)
        try {
            $mf = $zip.GetEntry('META-INF/MANIFEST.MF')
            if (-not $mf) { return 'tampered' }
            $r = New-Object IO.StreamReader($mf.Open()); $text = $r.ReadToEnd(); $r.Close()
            if ($text -notmatch 'Premain-Class:\s*com\.modrinth\.theseus\.agent\.TheseusAgent') { return 'tampered' }
            foreach ($e in $zip.Entries) {
                if ($e.FullName.EndsWith('/')) { continue }
                if ($e.FullName -notmatch '^(META-INF/|com/modrinth/theseus/)') { return 'tampered' }
            }
            return 'ok'
        } finally { $zip.Dispose() }
    } catch { return $null }
}

# Read a jar (or a jar-shaped temp file) and return its mod id/name/version
# from fabric.mod.json, quilt.mod.json or META-INF/mods.toml, plus its
# top-level packages. Returns $null if the file isn't a readable zip.
function Get-JarModInfo([string]$path) {
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [IO.Compression.ZipFile]::OpenRead($path)
    } catch { return $null }
    try {
        $info = [pscustomobject]@{ Id = $null; Name = $null; Version = ''; Packages = @() }
        function ReadEntry($n) { $e = $zip.GetEntry($n); if (-not $e) { return $null }; $r = New-Object IO.StreamReader($e.Open()); $t = $r.ReadToEnd(); $r.Close(); $t }
        $j = ReadEntry 'fabric.mod.json'
        if (-not $j) { $j = ReadEntry 'quilt.mod.json' }
        if ($j) {
            $info.Id      = [regex]::Match($j, '"id"\s*:\s*"([^"]+)"').Groups[1].Value
            $info.Name    = [regex]::Match($j, '"name"\s*:\s*"([^"]+)"').Groups[1].Value
            $info.Version = [regex]::Match($j, '"version"\s*:\s*"([^"]+)"').Groups[1].Value
        } else {
            $t = ReadEntry 'META-INF/mods.toml'
            if (-not $t) { $t = ReadEntry 'META-INF/neoforge.mods.toml' }
            if ($t) {
                $info.Id      = [regex]::Match($t, 'modId\s*=\s*"([^"]+)"').Groups[1].Value
                $info.Name    = [regex]::Match($t, 'displayName\s*=\s*"([^"]+)"').Groups[1].Value
                $info.Version = [regex]::Match($t, 'version\s*=\s*"([^"]+)"').Groups[1].Value
            }
        }
        if (-not $info.Id) { $info.Id = $null }
        $info.Packages = @($zip.Entries | Where-Object { $_.FullName -like '*.class' } |
            ForEach-Object { ($_.FullName -split '/')[0..([Math]::Min(1, ($_.FullName -split '/').Count - 2))] -join '.' } |
            Sort-Object -Unique | Select-Object -First 8)
        return $info
    } finally { $zip.Dispose() }
}

# ------------------------------ report -------------------------------
$Script:Report  = New-Object System.Collections.Generic.List[object]
$Script:Current = $null

function Add-Section([string]$Title) {
    $Script:Current = [pscustomobject]@{ Title = $Title; Items = New-Object System.Collections.Generic.List[object] }
    $Script:Report.Add($Script:Current)
    Write-Host ''
    Write-Host "=== $Title ===" -ForegroundColor Cyan
}

# How much each finding counts toward the suspicion score (0-1).
# Matched against "LEVEL|text"; first match wins. Unmatched: FLAG 0.30, WARN 0.03.
# Tune these to your server - they are judgement calls, not measured odds.
$Script:Weights = @(
    ,@('Doomsday client found', 0.75)
    ,@('Cheat mod detected by Yarp', 0.60)
    ,@('Cheat mod detected by Habibi', 0.45)
    ,@('tampered or disallowed mods', 0.15)
    ,@('possible false flag', 0.05)
    ,@('flagged prefetch files', 0.10)
    ,@('ShellSearch found', 0.05)
    ,@('theseus\.jar but contains extra', 0.85)
    ,@('Unknown -javaagent', 0.65)
    ,@('Native agent loaded', 0.55)
    ,@('JNativeHook loaded into javaw', 0.45)
    ,@('Unsigned DLL loaded into javaw', 0.40)
    ,@('Hidden files or folders inside the mods', 0.50)
    ,@('DisableAttachMechanism', 0.40)
    ,@('^FLAG\|.*log was cleared', 0.45)
    ,@('^WARN\|.*log was cleared', 0.10)
    ,@('USN journal (is not active|was created)', 0.45)
    ,@('prefetch files were deleted', 0.45)
    ,@('^FLAG\|.*(Prefetch is disabled|Prefetch folder is empty|nearly empty)', 0.45)
    ,@('^FLAG\|.*BAM (has no entries|driver)', 0.40)
    ,@('^FLAG\|.*Defender exclusions', 0.40)
    ,@('^WARN\|.*Defender exclusions', 0.08)
    ,@('Test signing is ON|integrity checks are OFF', 0.35)
    ,@('^FLAG\|(SysMain|PcaSvc|EventLog) is', 0.25)
    ,@('loaded jars from outside', 0.25)
    ,@('running a jar from an unusual place', 0.20)
    ,@('JNativeHook files in Temp', 0.20)
    ,@('not normal mods', 0.15)
    ,@('Xbootclasspath', 0.15)
    ,@('Modified Minecraft jar', 0.60)
    ,@('Custom versions in', 0.12)
    ,@('suspicious names|keyword list|Running programs worth asking', 0.12)
    ,@('Jars opened by double-click', 0.12)
    ,@('suspicious command', 0.10)
    ,@('NOT in the folder anymore', 0.10)
    ,@('Startup entries worth checking', 0.10)
    ,@('virtual machine', 0.10)
    ,@('Secure Boot is OFF', 0.08)
    ,@('jar file\(s\) deleted or renamed|Files added or changed', 0.02)
)

function Get-FindingWeight([string]$Level, [string]$Text) {
    if ($Level -ne 'FLAG' -and $Level -ne 'WARN') { return 0 }
    $key = "$Level|$Text"
    foreach ($w in $Script:Weights) { if ($key -match $w[0]) { return [double]$w[1] } }
    if ($Level -eq 'FLAG') { return 0.30 } else { return 0.03 }
}

# Level: OK, INFO, WARN (look closer), FLAG (strong red flag)
# Never print login secrets: Minecraft launchers pass the account's session token on the command line
function Hide-Secrets([string]$s) {
    if (-not $s) { return $s }
    $s = $s -replace '(?i)(--(accessToken|session|xuid|clientId|msaToken|refreshToken)\s+)("[^"]*"|\S+)', '$1[hidden]'
    $s = $s -replace '(?i)((access_?token|session_?id|refresh_?token|auth_?token)\s*[=:]\s*)("[^"]*"|[^\s&;,]+)', '$1[hidden]'
    $s = $s -replace 'eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}', '[hidden token]'
    return $s
}

function Add-Finding([string]$Level, [string]$Text, [string]$Detail = '') {
    $Text = Hide-Secrets $Text; $Detail = Hide-Secrets $Detail
    $Script:Current.Items.Add([pscustomobject]@{ Level = $Level; Text = $Text; Detail = $Detail; Weight = (Get-FindingWeight $Level $Text); Section = $Script:Current.Title })
    $color = @{ OK = 'Green'; INFO = 'Gray'; WARN = 'Yellow'; FLAG = 'Red' }[$Level]
    Write-Host ('[{0}] {1}' -f $Level, $Text) -ForegroundColor $color
    if ($Detail) {
        $lines = $Detail -split "`n"
        $lines | Select-Object -First 15 | ForEach-Object { Write-Host "      $_" -ForegroundColor DarkGray }
        if ($lines.Count -gt 15) { Write-Host "      ... ($($lines.Count - 15) more lines in the report)" -ForegroundColor DarkGray }
    }
}

# Combine finding weights into a 0-99 suspicion score.
# FLAGs combine as independent signals; WARNs together can add at most 30%,
# so a pile of minor leads on a normal PC can't push someone into "likely".
function Get-Verdict {
    $all  = @($Script:Report | ForEach-Object { $_.Items })
    $flagItems = @($all | Where-Object { $_.Level -eq 'FLAG' -and $_.Weight -gt 0 })
    $warnItems = @($all | Where-Object { $_.Level -eq 'WARN' -and $_.Weight -gt 0 })
    $pf = 1.0; foreach ($i in $flagItems) { $pf *= (1 - $i.Weight) }
    $pw = 1.0; foreach ($i in $warnItems) { $pw *= (1 - $i.Weight) }
    $flagP = 1 - $pf
    $warnP = [Math]::Min(0.30, 1 - $pw)
    $score = [int][Math]::Round(100 * (1 - (1 - $flagP) * (1 - $warnP)))
    if ($score -gt 99) { $score = 99 }
    $band = switch ($score) {
        { $_ -ge 70 } { 'HIGH - strong evidence, review the top reasons and ban if they hold up'; break }
        { $_ -ge 40 } { 'SUSPICIOUS - real red flags, dig into the top reasons before deciding'; break }
        { $_ -ge 15 } { 'SOME CONCERNS - ask the player about the reasons below'; break }
        default       { 'LOW - nothing significant found by the automated checks' }
    }
    $top = @($all | Where-Object { $_.Weight -gt 0 } | Sort-Object Weight -Descending | Select-Object -First 8)
    $cleanup = @($all | Where-Object { $_.Weight -ge 0.25 -and $_.Text -match '(?i)cleared|deleted|recreated|empty|disabled|not active|stopped' })
    $cheat   = @($all | Where-Object { $_.Weight -ge 0.25 -and $_.Text -match '(?i)javaagent|agent|DLL|JNativeHook|Hidden files|theseus|unusual place|outside game|Cheat mod|Doomsday' })
    [pscustomobject]@{
        Score = $score; Band = $band; Top = $top
        Flags = $flagItems.Count; Warns = $warnItems.Count
        Cleanup = $cleanup.Count; Cheat = $cheat.Count
        Live = [bool](Get-Process javaw -ErrorAction SilentlyContinue)
        SecureBootOff = [bool]($all | Where-Object { $_.Text -match 'Secure Boot is OFF' })
    }
}

function Write-Summary($v) {
    Write-Host ''
    Write-Host '==================== SUMMARY ====================' -ForegroundColor Cyan
    $c = 'Green'; if ($v.Score -ge 70) { $c = 'Red' } elseif ($v.Score -ge 40) { $c = 'DarkYellow' } elseif ($v.Score -ge 15) { $c = 'Yellow' }
    Write-Host ("  Suspicion score: {0}%" -f $v.Score) -ForegroundColor $c
    Write-Host "  $($v.Band)" -ForegroundColor $c
    Write-Host ("  FLAG: {0}   WARN: {1}   cheat-evidence findings: {2}   cleanup-evidence findings: {3}" -f $v.Flags, $v.Warns, $v.Cheat, $v.Cleanup)
    if ($v.Top) {
        Write-Host '  Top reasons:'
        foreach ($t in $v.Top) { Write-Host ("   [{0}] {1}  ({2:P0})" -f $t.Level, $t.Text, $t.Weight) -ForegroundColor Gray }
    }
    if ($v.SecureBootOff) { Write-Host '  RULE: Secure Boot is OFF - a ban under your server rules regardless of the score.' -ForegroundColor Red }
    Write-Host '  Option [1] skips the mod analyzers and extra scripts - [0] runs them.' -ForegroundColor DarkGray
    if (-not $v.Live) { Write-Host '  Minecraft was not running, so live process checks were skipped.' -ForegroundColor DarkGray }
    Write-Host '==================================================' -ForegroundColor Cyan
}

function Save-Report {
    if ($Script:Report.Count -eq 0) { return }
    $desk = [Environment]::GetFolderPath('Desktop')
    $file = Join-Path $desk ('SS_Report_{0}_{1}.html' -f $env:COMPUTERNAME, (Get-Date -Format 'yyyyMMdd_HHmmss'))
    $all   = $Script:Report | ForEach-Object { $_.Items }
    $flags = @($all | Where-Object Level -eq 'FLAG').Count
    $warns = @($all | Where-Object Level -eq 'WARN').Count
    $os    = Get-CimInstance Win32_OperatingSystem
    function E($t) { [System.Net.WebUtility]::HtmlEncode([string]$t) }
    $v = Get-Verdict
    $scoreClass = 'bO'; if ($v.Score -ge 40) { $scoreClass = 'bF' } elseif ($v.Score -ge 15) { $scoreClass = 'bW' }

    $sb = New-Object Text.StringBuilder
    [void]$sb.Append(@"
<!doctype html><html><head><meta charset="utf-8"><title>SS Report - $(E $env:COMPUTERNAME)</title>
<style>
body{font-family:Segoe UI,Arial,sans-serif;background:#111418;color:#e6e6e6;margin:0;padding:24px;max-width:1100px}
h1{margin:0 0 4px}h2{margin:28px 0 8px;border-bottom:1px solid #333;padding-bottom:4px}
.meta{color:#9aa0a6;font-size:14px}.sum{display:flex;gap:12px;margin:16px 0}
.box{padding:10px 16px;border-radius:8px;font-weight:600}
.FLAG{color:#ff6b6b}.WARN{color:#ffd166}.OK{color:#6bd68a}.INFO{color:#9aa0a6}
.bF{background:#3a1717}.bW{background:#3a3217}.bO{background:#173a22}
.verdict{font-size:18px;margin:6px 0 8px}.item{margin:6px 0}.lvl{display:inline-block;width:52px;font-weight:700}
pre{background:#1b1f24;border:1px solid #2a2f36;border-radius:6px;padding:8px;white-space:pre-wrap;word-break:break-all;font-size:12px;margin:4px 0 10px 52px;max-height:420px;overflow:auto}
</style></head><body>
<h1>SS Report - $(E $env:COMPUTERNAME)</h1>
<div class="meta">User: $(E $env:USERNAME) &middot; Generated: $(Get-Date) &middot; Boot: $(E $os.LastBootUpTime) &middot; Tonytheboi Auto Screenshare v$Script:Version</div>
<div class="sum"><div class="box $scoreClass">Suspicion score: $($v.Score)%</div><div class="box bF">FLAG: $flags</div><div class="box bW">WARN: $warns</div></div>
<div class="verdict"><b>$(E $v.Band)</b></div>
$(if ($v.SecureBootOff) { "<div class='verdict FLAG'><b>Rule: Secure Boot is OFF - a ban under your server rules regardless of the score.</b></div>" })
<div class="meta">Cheat-evidence findings: $($v.Cheat) &middot; Cleanup-evidence findings: $($v.Cleanup)$(if (-not $v.Live) { ' &middot; Minecraft was not running, live checks skipped' })</div>
<h2>Summary - top reasons</h2>
$(if ($v.Top) { ($v.Top | ForEach-Object { "<div class='item'><span class='lvl $($_.Level)'>$($_.Level)</span>$(E $_.Text) <span class='meta'>($(E $_.Section), weight $([int]($_.Weight*100))%)</span></div>" }) -join "`n" } else { "<div class='item OK'>No red flags or warnings.</div>" })
<div class="meta" style="margin-top:10px">The score is a weighted sum of the automated checks, not a measured probability. It does not include the mod analyzers or kernel dump - run those and weigh them yourself. Never ban on the number alone: check the reasons.</div>
<div class="meta">FLAG = strong red flag. WARN = look closer / ask the player. A single WARN is a lead, not a verdict.</div>
"@)
    foreach ($s in $Script:Report) {
        [void]$sb.Append("<h2>$(E $s.Title)</h2>")
        foreach ($i in $s.Items) {
            [void]$sb.Append("<div class='item'><span class='lvl $($i.Level)'>$($i.Level)</span>$(E $i.Text)</div>")
            if ($i.Detail) { [void]$sb.Append("<pre>$(E $i.Detail)</pre>") }
        }
    }
    [void]$sb.Append('</body></html>')
    # Desktop can be blocked (OneDrive, Controlled Folder Access) - fall back to folders that are always writable
    $name = Split-Path $file -Leaf
    $saved = $null
    foreach ($try in @($file, (Join-Path 'C:\SSReport' $name), (Join-Path $env:TEMP $name))) {
        try {
            $dir = Split-Path $try -Parent
            if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop | Out-Null }
            [IO.File]::WriteAllText($try, $sb.ToString(), [Text.Encoding]::UTF8)
            if (Test-Path -LiteralPath $try) { $saved = $try; break }
        } catch { Write-Host "  Could not save to $try ($($_.Exception.Message))" -ForegroundColor DarkYellow }
    }
    if (-not $saved) { Write-Host 'Report could NOT be saved anywhere - take screenshots of this window.' -ForegroundColor Red; return }
    $file = $saved
    Write-Summary $v
    Write-Host "Report saved: $file" -ForegroundColor Green
    Start-Process $file
}

# ------------------------------ prefetch helpers ---------------------
function Read-PrefetchBytes([string]$path) {
    $bytes = [IO.File]::ReadAllBytes($path)
    if ($bytes.Length -lt 8) { return $null }
    if ($bytes[0] -eq 0x4D -and $bytes[1] -eq 0x41 -and $bytes[2] -eq 0x4D) {   # "MAM" = compressed (Win10/11)
        $size = [BitConverter]::ToInt32($bytes, 4)
        $comp = New-Object byte[] ($bytes.Length - 8)
        [Array]::Copy($bytes, 8, $comp, 0, $comp.Length)
        $out = New-Object byte[] $size
        [uint32]$ws1 = 0; [uint32]$ws2 = 0
        [void][SSNative]::RtlGetCompressionWorkSpaceSize(4, [ref]$ws1, [ref]$ws2)
        $work = New-Object byte[] ([Math]::Max([int]$ws1, 1))
        [int]$final = 0
        $st = [SSNative]::RtlDecompressBufferEx(4, $out, $size, $comp, $comp.Length, [ref]$final, $work)
        if ($st -ne 0) { return $null }
        return $out
    }
    return $bytes
}

function Get-PrefetchRunTimes([byte[]]$d) {
    $times = @()
    if (-not $d -or $d.Length -lt 0xD0) { return $times }
    $ver = [BitConverter]::ToInt32($d, 0)
    $count = 1; if ($ver -ge 26) { $count = 8 }
    for ($i = 0; $i -lt $count; $i++) {
        $ft = [BitConverter]::ToInt64($d, 0x80 + 8 * $i)
        if ($ft -gt 0) {
            try {
                $t = [DateTime]::FromFileTime($ft)
                if ($t.Year -ge 2015 -and $t -le (Get-Date).AddDays(1)) { $times += $t }
            } catch {}
        }
    }
    return ($times | Sort-Object -Descending)
}

function Get-PrefetchJarRefs([byte[]]$d) {
    if (-not $d) { return @() }
    $found = @()
    foreach ($off in 0, 1) {
        if ($d.Length -le $off) { continue }
        $s = [Text.Encoding]::Unicode.GetString($d, $off, $d.Length - $off)
        $ms = [regex]::Matches($s, '\\(?:VOLUME\{[^}\x00]{1,80}\}|DEVICE\\HARDDISKVOLUME\d+)\\[^\x00]{1,400}?\.JAR(?=\x00)', 'IgnoreCase')
        foreach ($m in $ms) { $found += (Convert-DevicePath $m.Value) }
    }
    return ($found | Sort-Object -Unique)
}

# =====================================================================
#  CHECKS
# =====================================================================

function Test-SystemInfo {
    Add-Section 'System and Minecraft processes'
    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem
    $up = (Get-Date) - $os.LastBootUpTime
    Add-Finding 'INFO' ("{0} ({1}) - {2} {3}" -f $env:COMPUTERNAME, $env:USERNAME, $os.Caption, $os.Version) ("Installed: {0}`nBooted:    {1}`nUptime:    {2:%d}d {2:hh}h {2:mm}m" -f $os.InstallDate, $os.LastBootUpTime, $up)
    if ($up.TotalMinutes -lt 60) { Add-Finding 'WARN' ("PC was booted {0:N0} minutes ago - memory evidence from before the reboot is gone" -f $up.TotalMinutes) }
    if ("$($cs.Manufacturer) $($cs.Model)" -match '(?i)vmware|virtualbox|virtual machine|qemu|kvm|hyper-v|parallels|xen') {
        Add-Finding 'WARN' "Running inside a virtual machine: $($cs.Manufacturer) $($cs.Model)"
    }

    $procs = Get-CimInstance Win32_Process -Filter "Name like 'java%'"
    if (-not $procs) { Add-Finding 'WARN' 'No java/javaw process running - Minecraft is closed, so live checks (memory, command line) are not possible'; return }
    $javaw = @($procs | Where-Object Name -eq 'javaw.exe')
    if ($javaw.Count -gt 1) { Add-Finding 'WARN' "$($javaw.Count) javaw.exe processes running - make sure you know which is the game and what the others are" }
    foreach ($p in $procs) {
        $start = $p.CreationDate
        $age = (Get-Date) - $start
        Add-Finding 'INFO' ("{0} PID {1} - started {2} ({3:N0} min ago)" -f $p.Name, $p.ProcessId, $start, $age.TotalMinutes) ("Path: {0}`nCommand line:`n{1}" -f $p.ExecutablePath, $p.CommandLine)
        if ($age.TotalMinutes -lt 15) { Add-Finding 'WARN' ("PID {0} started only {1:N0} minutes ago - game may have been relaunched before the SS" -f $p.ProcessId, $age.TotalMinutes) }
        $cl = [string]$p.CommandLine
        foreach ($m in [regex]::Matches($cl, '-javaagent:("[^"]+"|\S+)')) {
            $agent = $m.Groups[1].Value.Trim('"')
            $modrinth = Test-ModrinthAgent $agent
            if ($modrinth -eq 'ok') { Add-Finding 'INFO' "Modrinth App launcher agent on PID $($p.ProcessId) (verified contents): $agent" }
            elseif ($modrinth -eq 'tampered') { Add-Finding 'FLAG' "Agent named like Modrinth's theseus.jar but contains extra classes on PID $($p.ProcessId): $agent" }
            elseif ($agent -notmatch $Script:KnownJarDirs) { Add-Finding 'FLAG' "Unknown -javaagent on PID $($p.ProcessId): $agent" }
            else { Add-Finding 'INFO' "Launcher javaagent on PID $($p.ProcessId): $agent" }
        }
        foreach ($m in [regex]::Matches($cl, '-(agentpath|agentlib):("[^"]+"|\S+)')) { Add-Finding 'FLAG' "Native agent loaded on PID $($p.ProcessId): $($m.Value)" }
        if ($cl -match '-Xbootclasspath') { Add-Finding 'WARN' "PID $($p.ProcessId) uses -Xbootclasspath (classes injected ahead of the game)" }
        if ($cl -match 'DisableAttachMechanism') { Add-Finding 'FLAG' "PID $($p.ProcessId) has -XX:+DisableAttachMechanism (blocks inspection tools)" }
        $jm = [regex]::Match($cl, '-jar\s+("[^"]+"|\S+)')
        if ($jm.Success) {
            $jar = $jm.Groups[1].Value.Trim('"')
            if ($jar -notmatch $Script:KnownJarDirs) { Add-Finding 'WARN' "PID $($p.ProcessId) is running a jar from an unusual place: $jar" }
        }
        if ($p.ExecutablePath -and (Test-OddPath $p.ExecutablePath)) { Add-Finding 'WARN' "Java running from an unusual path: $($p.ExecutablePath)" }
        Test-JavawModules $p
    }
}

# Native DLLs loaded into a java process. Catches DLL-injected clients and
# Java autoclickers that hook the mouse (JNativeHook), which never show up
# in the mods folder or the command line.
function Test-JavawModules($p) {
    $proc = Get-Process -Id $p.ProcessId
    if (-not $proc) { return }
    $mods = @($proc.Modules | ForEach-Object FileName | Where-Object { $_ } | Sort-Object -Unique)
    if (-not $mods) { Add-Finding 'WARN' "Could not list DLLs loaded in PID $($p.ProcessId) (protected process or access denied)"; return }
    $javaHome = ''
    if ($p.ExecutablePath) { $javaHome = Split-Path (Split-Path $p.ExecutablePath -Parent) -Parent }
    # Natives the game and common mods unpack and load (often unsigned)
    $knownNative = '(?i)lwjgl|glfw|openal|jemalloc|jinput|jnidispatch|\bjna|discord|sqlite|zstd|lz4|rocksdb|jcef|libcef|chrome_elf|libGLESv2|libEGL|d3dcompiler|vulkan|nvoglv|atio6axx|ig\d+icd|amdxx|nvd3dum|OverlayHook|gameoverlay|RTSSHooks|obs-|graphics-hook|nahimic|sonic|nvspcap|opus4j|rnnoise4j|speex4j|lame4j|imgui|onnxruntime|c2me-opts-natives|plusrenderer|EOSSDK|eos_jni|xaudio2|medal-hook'
    $flaggedHook = @(); $unsigned = @(); $other = @()
    foreach ($m in $mods) {
        if ($m -like "$env:windir\*") { continue }
        if ($javaHome -and $m -like "$javaHome\*") { continue }
        $name = Split-Path $m -Leaf
        if ($name -match '(?i)JNativeHook') { $flaggedHook += $m; continue }
        $other += $m
        if ($name -match $knownNative -or $m -match $Script:KnownJarDirs) { continue }
        $sig = (Get-AuthenticodeSignature -LiteralPath $m).Status
        if ("$sig" -ne 'Valid') { $unsigned += "$m   [$sig]" }
    }
    if ($other) { Add-Finding 'INFO' "Non-Windows DLLs loaded in PID $($p.ProcessId)" ($other -join "`n") }
    if ($flaggedHook) { Add-Finding 'WARN' "JNativeHook loaded into javaw PID $($p.ProcessId) - global mouse/keyboard hook used by Java autoclickers" ($flaggedHook -join "`n") }
    if ($unsigned) { Add-Finding 'WARN' "Unsigned DLL loaded into javaw PID $($p.ProcessId) - check what each one is" ($unsigned -join "`n") }
    elseif (-not $flaggedHook) { Add-Finding 'OK' "No unknown unsigned DLLs loaded in PID $($p.ProcessId)" }
}

function Test-Services {
    Add-Section 'Services'
    $crit = [ordered]@{ SysMain = 'FLAG'; PcaSvc = 'FLAG'; EventLog = 'FLAG'; DPS = 'WARN'; DiagTrack = 'WARN'; DusmSvc = 'WARN' }
    $boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
    $display = @{}
    foreach ($n in $crit.Keys) {
        $s = Get-CimInstance Win32_Service -Filter "Name='$n'"
        if (-not $s) { Add-Finding 'WARN' "$n service not found"; continue }
        $display[$s.DisplayName] = $n
        if ($s.State -eq 'Running' -and $s.StartMode -ne 'Disabled') { Add-Finding 'OK' "$n running ($($s.StartMode))" }
        else { Add-Finding $crit[$n] "$n is $($s.State), start mode $($s.StartMode)" }
    }
    # SysMain off = prefetch stops recording. Find when it was changed and by which account.
    $sm = Get-CimInstance Win32_Service -Filter "Name='SysMain'"
    if ($sm -and ($sm.State -ne 'Running' -or $sm.StartMode -eq 'Disabled')) {
        $lastPf = Get-ChildItem 'C:\Windows\Prefetch' -Filter '*.pf' -Force | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        $chg = @()
        foreach ($e in Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 7040 } -MaxEvents 5000) {
            if ($e.Message -notmatch '(?i)SysMain|Superfetch') { continue }
            $who = ''
            if ($e.UserId) { try { $who = $e.UserId.Translate([Security.Principal.NTAccount]).Value } catch { $who = "$($e.UserId)" } }
            $chg += ('{0}  by {1}  {2}' -f $e.TimeCreated, $who, ($e.Message -replace '\s+', ' '))
            if ($chg.Count -ge 10) { break }
        }
        $txt = 'Newest prefetch file: '
        if ($lastPf) { $txt += ('{0} ({1}) - nothing run after this is in prefetch' -f $lastPf.LastWriteTime, $lastPf.Name) } else { $txt += 'none' }
        if ($chg) { $txt += "`nSysMain start-type changes (System log, newest first):`n" + ($chg -join "`n") }
        else { $txt += "`nNo SysMain start-type change found in the System log (the log may not reach back far enough)" }
        $txt += "`nSee 'Execution history without prefetch' (PCA, UserAssist, MuiCache) for what ran since."
        Add-Finding 'WARN' 'SysMain is off - when and by which account it was changed' $txt
    }

    $bam = Get-CimInstance Win32_SystemDriver -Filter "Name='bam'"
    if (-not $bam) { Add-Finding 'WARN' 'BAM driver not present (older Windows build?)' }
    elseif ($bam.State -ne 'Running') { Add-Finding 'FLAG' "BAM driver is $($bam.State), start mode $($bam.StartMode)" }
    else { Add-Finding 'OK' 'BAM driver running' }

    $hits = @()
    foreach ($e in Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 7036, 7040; StartTime = $boot }) {
        $dn = [string]$e.Properties[0].Value
        if (-not $display.ContainsKey($dn)) { continue }
        if ($e.Id -eq 7036 -and ([string]$e.Properties[1].Value) -match '(?i)running|en cours|wird ausgef|in esecuzione|en ejecuci') { continue }
        $hits += ('{0}  [{1}] {2}' -f $e.TimeCreated, $e.Id, ($e.Message -replace '\s+', ' '))
    }
    if ($hits) { Add-Finding 'WARN' "These services were stopped or had their start type changed since boot ($boot)" ($hits -join "`n") }
    else { Add-Finding 'OK' 'No stops or start-type changes for these services since boot' }
}

function Test-SecureBoot {
    Add-Section 'Secure Boot and boot configuration'
    try {
        $sbOn = Confirm-SecureBootUEFI -ErrorAction Stop
        if ($sbOn) { Add-Finding 'OK' 'Secure Boot is ON' } else { Add-Finding 'FLAG' 'Secure Boot is OFF (ban per server rules)' }
    } catch {
        Add-Finding 'WARN' 'Secure Boot check not supported - legacy BIOS mode, Secure Boot cannot be on' $_.Exception.Message
    }
    $bcd = (& bcdedit /enum '{current}' 2>&1) | Out-String
    if ($bcd -match '(?im)^\s*testsigning\s+Yes') { Add-Finding 'FLAG' 'Test signing is ON (unsigned drivers can load)' }
    if ($bcd -match '(?im)^\s*nointegritychecks\s+Yes') { Add-Finding 'FLAG' 'Driver integrity checks are OFF' }
    if ($bcd -match '(?im)^\s*debug\s+Yes') { Add-Finding 'WARN' 'Kernel debugging is enabled' }
    if ($bcd -notmatch '(?im)testsigning\s+Yes|nointegritychecks\s+Yes') { Add-Finding 'OK' 'No test signing / integrity check bypass in boot config' }
    Add-Finding 'INFO' 'bcdedit output' $bcd.Trim()
}

function Test-EventLogs {
    Add-Section 'Event logs'
    $any = $false
    foreach ($c in @(@{ Log = 'Security'; Id = 1102 }, @{ Log = 'System'; Id = 104 })) {
        $ev = Get-WinEvent -FilterHashtable @{ LogName = $c.Log; Id = $c.Id } -MaxEvents 10
        if ($ev) {
            $any = $true
            $recent = @($ev | Where-Object { $_.TimeCreated -gt (Get-Date).AddDays(-7) })
            $lvl = 'WARN'; if ($recent.Count) { $lvl = 'FLAG' }
            Add-Finding $lvl "$($c.Log) log was cleared $($ev.Count) time(s) (event $($c.Id))" (($ev | ForEach-Object { "{0}  {1}" -f $_.TimeCreated, ($_.Message -replace '\s+', ' ') }) -join "`n")
        }
    }
    if (-not $any) { Add-Finding 'OK' 'No record of the Security or System log being cleared' }
    foreach ($log in 'Security', 'System', 'Application') {
        $oldest = Get-WinEvent -LogName $log -MaxEvents 1 -Oldest
        if ($oldest) {
            $lvl = 'INFO'; if ($oldest.TimeCreated -gt (Get-Date).AddHours(-$Script:RecentHrs)) { $lvl = 'WARN' }
            Add-Finding $lvl "$log log starts at $($oldest.TimeCreated)$(if ($lvl -eq 'WARN') { ' - very recent, log may have been wiped' })"
        } else { Add-Finding 'WARN' "$log log is empty or unreadable" }
    }
}

function Test-PSHistory {
    Add-Section 'PowerShell history'
    $pattern = '(?i)remove-item|\bdel\b|\brm\b|\berase\b|prefetch|wevtutil|clear-eventlog|fsutil|\busn\b|stop-service|set-service|sc(\.exe)?\s+(config|stop|delete)|\biwr\b|\birm\b|\biex\b|invoke-webrequest|invoke-restmethod|invoke-expression|downloadfile|start-bitstransfer|\.jar\b|bcdedit|add-mppreference|set-mppreference|reg\s+delete|clear-history|recycle'
    $files = Get-ChildItem 'C:\Users\*\AppData\Roaming\Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt' -Force
    $mine = Join-Path $env:APPDATA 'Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt'
    if (-not (Test-Path $mine)) { Add-Finding 'WARN' "No PowerShell history for $env:USERNAME - never used PowerShell interactively, or the file was deleted" }
    foreach ($f in $files) {
        $user = ($f.FullName -split '\\')[2]
        $lines = @(Get-Content $f.FullName)
        $lvl = 'INFO'; if ($lines.Count -lt 5) { $lvl = 'WARN' }
        Add-Finding $lvl ("{0}: {1} commands, last written {2}" -f $user, $lines.Count, $f.LastWriteTime) ("Last 20 commands:`n" + (($lines | Select-Object -Last 20) -join "`n"))
        $hits = @()
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match $pattern -and $lines[$i] -notmatch $Script:SSUrls) { $hits += ('line {0}: {1}' -f ($i + 1), $lines[$i]) }
        }
        if ($hits) { Add-Finding 'WARN' "$user - $($hits.Count) suspicious command(s) in history (deleting, downloading, logs, services)" ($hits -join "`n") }
        else { Add-Finding 'OK' "$user - no suspicious commands in history" }
    }
    if (Test-Path $mine) {
        $hf = Get-Item $mine -Force
        $n = @(Get-Content $mine).Count
        $evCount = 0
        foreach ($ln in 'Windows PowerShell', 'Microsoft-Windows-PowerShell/Operational') { $ll = Get-WinEvent -ListLog $ln; if ($ll) { $evCount += $ll.RecordCount } }
        if ($n -lt 20 -and $evCount -gt 1000) {
            Add-Finding 'WARN' "PowerShell history for $env:USERNAME has only $n commands but the PowerShell event logs hold $evCount events - the history file may have been deleted and restarted" "History file created $($hf.CreationTime), last written $($hf.LastWriteTime)"
        }
    }
}

function Test-Prefetch {
    Add-Section 'Prefetch'
    $ep = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters').EnablePrefetcher
    if ($ep -eq 0) { Add-Finding 'FLAG' 'Prefetch is disabled in the registry (EnablePrefetcher = 0)' }
    $pf = @(Get-ChildItem 'C:\Windows\Prefetch' -Filter '*.pf' -Force | Sort-Object LastWriteTime -Descending)
    if ($pf.Count -eq 0) { Add-Finding 'FLAG' 'Prefetch folder is empty - it was cleared'; return }
    $oldest = ($pf | Sort-Object CreationTime | Select-Object -First 1).CreationTime
    $msg = "{0} prefetch files, oldest created {1}" -f $pf.Count, $oldest
    if ($pf.Count -lt 30) { Add-Finding 'FLAG' "$msg - nearly empty, likely cleared" }
    elseif ($oldest -gt (Get-Date).AddHours(-$Script:RecentHrs)) { Add-Finding 'WARN' "$msg - nothing older than $($Script:RecentHrs)h, likely cleared" }
    else { Add-Finding 'OK' $msg }

    $recent = $pf | Select-Object -First 50
    Add-Finding 'INFO' 'Last 50 programs run (newest first)' (($recent | ForEach-Object { '{0}  {1}' -f $_.LastWriteTime, $_.Name }) -join "`n")

    $kw = @()
    foreach ($f in $pf) { $w = Test-CheatWord $f.Name; if ($w) { $kw += ('{0}  {1}   (matched "{2}")' -f $f.LastWriteTime, $f.Name, $w) } }
    if ($kw) { Add-Finding 'WARN' "Prefetch entries with suspicious names - check what these are" ($kw -join "`n") }
    else { Add-Finding 'OK' 'No prefetch names match the keyword list' }
}

function Test-BAM {
    Add-Section 'BAM (Background Activity Moderator)'
    $rows = @()
    foreach ($root in 'HKLM:\SYSTEM\CurrentControlSet\Services\bam\State\UserSettings', 'HKLM:\SYSTEM\CurrentControlSet\Services\bam\UserSettings') {
        foreach ($sidKey in Get-ChildItem $root) {
            $key = Get-Item $sidKey.PSPath
            foreach ($name in $key.GetValueNames()) {
                if ($name -notlike '\Device\*') { continue }
                $val = $key.GetValue($name)
                if ($val -isnot [byte[]] -or $val.Length -lt 8) { continue }
                $t = [DateTime]::FromFileTime([BitConverter]::ToInt64($val, 0))
                $rows += [pscustomobject]@{ Time = $t; Path = (Convert-DevicePath $name) }
            }
        }
    }
    if (-not $rows) { Add-Finding 'FLAG' 'BAM has no entries - it was cleared or disabled'; return }
    $rows = $rows | Sort-Object Time -Descending
    $since = (Get-Date).AddHours(-$Script:RecentHrs)
    $recent = @($rows | Where-Object Time -gt $since)
    Add-Finding 'INFO' "$($rows.Count) BAM entries, $($recent.Count) in the last $($Script:RecentHrs)h"

    $detail = @(); $odd = @()
    foreach ($r in ($rows | Where-Object Time -gt (Get-Date).AddDays(-7))) {
        $exists = Test-Path -LiteralPath $r.Path
        $sig = 'deleted'
        if ($exists) { $sig = (Get-AuthenticodeSignature -LiteralPath $r.Path).Status }
        $line = '{0}  [{1}]  {2}' -f $r.Time, $sig, $r.Path
        if ($r.Time -gt $since) { $detail += $line }
        $why = @()
        if (-not $exists) { $why += 'file deleted after running' }
        elseif ("$sig" -ne 'Valid') { $why += "signature: $sig" }
        if (Test-OddPath $r.Path) { $why += 'unusual folder' }
        $w = Test-CheatWord $r.Path; if ($w) { $why += "name matches '$w'" }
        if ($why.Count -ge 2 -or $w -or (-not $exists -and $r.Time -gt $since)) { $odd += "$line   <- $($why -join ', ')" }
    }
    if ($detail) { Add-Finding 'INFO' "Programs run in the last $($Script:RecentHrs)h" ($detail -join "`n") }
    if ($odd) { Add-Finding 'WARN' 'BAM entries worth checking (last 7 days: deleted, unsigned in odd folders, or suspicious names)' ($odd -join "`n") }
    else { Add-Finding 'OK' 'Nothing suspicious in BAM for the last 7 days' }
}

function Test-Usn {
    Add-Section 'USN journal (deleted / renamed files on C:)'
    $q = (& fsutil usn queryjournal C: 2>&1) | Out-String
    $m = [regex]::Match($q, '0x[0-9a-fA-F]{16}')
    if (-not $m.Success) { Add-Finding 'FLAG' 'USN journal is not active on C: - it was deleted or disabled' $q.Trim(); return }
    $created = [DateTime]::FromFileTime([Convert]::ToInt64($m.Value.Substring(2), 16))
    $install = (Get-CimInstance Win32_OperatingSystem).InstallDate
    if ($created -gt (Get-Date).AddDays(-7) -and [Math]::Abs(($created - $install).TotalHours) -gt 24) {
        Add-Finding 'FLAG' "USN journal was created $created (Windows installed $install) - it was likely deleted and recreated"
    } else { Add-Finding 'OK' "USN journal active since $created" }

    Write-Host '  Reading the journal, this can take a minute...' -ForegroundColor DarkGray
    $lines = New-Object System.Collections.Generic.List[string]
    & fsutil usn readjournal C: csv 2>$null | ForEach-Object {
        if ($_ -match '(?i)\.(jar|exe|dll|pf)"?\s*,' -and $_ -match '(?i)delete|rename') { $lines.Add($_) }
    }
    if ($lines.Count -eq 0) { Add-Finding 'INFO' 'No deleted or renamed .jar/.exe/.dll/.pf files found in the journal'; return }
    $hdr = 0..24 | ForEach-Object { "c$_" }
    $events = @{}
    foreach ($r in ($lines | ConvertFrom-Csv -Header $hdr)) {
        $name = [string]$r.c1
        $isDel = $false; $isRen = $false
        if ($r.c3 -match '^0x[0-9a-fA-F]+$') {
            $bits = [Convert]::ToInt64($r.c3.Substring(2), 16)
            $isDel = ($bits -band 0x200) -ne 0
            $isRen = ($bits -band 0x1000) -ne 0
        } else {
            $isDel = "$($r.c4)" -match '(?i)delete'
            $isRen = "$($r.c4)" -match '(?i)rename old'
        }
        if (-not ($isDel -or $isRen)) { continue }
        $t = [datetime]::MinValue
        [void][datetime]::TryParse([string]$r.c5, [ref]$t)
        $action = 'renamed'; if ($isDel) { $action = 'deleted' }
        $events["$name|$action"] = [pscustomobject]@{ Name = $name; Action = $action; Time = $t }
    }
    $ev = $events.Values | Sort-Object Time -Descending

    $pfDel = @($ev | Where-Object { $_.Name -match '(?i)\.pf$' -and $_.Action -eq 'deleted' })
    if ($pfDel.Count -gt 10) { Add-Finding 'FLAG' "$($pfDel.Count) prefetch files were deleted - Prefetch was cleaned" (($pfDel | Select-Object -First 50 | ForEach-Object { '{0}  {1}' -f $_.Time, $_.Name }) -join "`n") }
    elseif ($pfDel.Count -gt 0) { Add-Finding 'WARN' "$($pfDel.Count) prefetch file(s) deleted" (($pfDel | ForEach-Object { '{0}  {1}' -f $_.Time, $_.Name }) -join "`n") }

    $jars = @($ev | Where-Object { $_.Name -match '(?i)\.jar$' })
    if ($jars) { Add-Finding 'WARN' "$($jars.Count) jar file(s) deleted or renamed - compare names and times to the SS (mod updates also do this)" (($jars | ForEach-Object { '{0}  {1,-8} {2}' -f $_.Time, $_.Action, $_.Name }) -join "`n") }
    else { Add-Finding 'OK' 'No jars deleted or renamed' }

    $cut = (Get-Date).AddHours(-3)
    $exe = @($ev | Where-Object { $_.Name -match '(?i)\.(exe|dll)$' -and $_.Time -gt $cut -and $_.Action -eq 'deleted' })
    if ($exe) { Add-Finding 'WARN' "$($exe.Count) exe/dll file(s) deleted in the last 3 hours" (($exe | ForEach-Object { '{0}  {1}' -f $_.Time, $_.Name }) -join "`n") }
    $kw = @($ev | Where-Object { Test-CheatWord $_.Name })
    if ($kw) { Add-Finding 'WARN' 'Deleted/renamed files with suspicious names' (($kw | ForEach-Object { '{0}  {1,-8} {2}' -f $_.Time, $_.Action, $_.Name }) -join "`n") }
}

function Test-Jars {
    Add-Section 'Executed jar files'
    # 1. Prefetch for java/javaw: files referenced
    $pfs = Get-ChildItem 'C:\Windows\Prefetch' -Force | Where-Object { $_.Name -match '^JAVAW?\.EXE-' }
    if (-not $pfs) { Add-Finding 'INFO' 'No java/javaw prefetch files' }
    foreach ($f in $pfs) {
        $d = Read-PrefetchBytes $f.FullName
        if (-not $d) { Add-Finding 'WARN' "Could not read $($f.Name)"; continue }
        $times = Get-PrefetchRunTimes $d
        $jars = Get-PrefetchJarRefs $d
        # Modrinth App's agent is extracted to %TEMP%\.tmpXXXX\theseus.jar on every launch.
        # If the file still exists, verify its contents; if it's gone, the launcher cleaned it up.
        $modrinthPat = '(?i)\\temp\\\.tmp[a-z0-9]+\\theseus\.jar$'
        $modrinthOk = @(); $modrinthBad = @(); $unknown = @()
        foreach ($j in $jars) {
            if ($j -match $Script:KnownJarDirs) { continue }
            if ($j -match $modrinthPat) {
                if (-not (Test-Path -LiteralPath $j)) { $modrinthOk += "$j   (temp copy already removed by the launcher)" }
                elseif ((Test-ModrinthAgent $j) -eq 'ok') { $modrinthOk += "$j   (contents verified)" }
                else { $modrinthBad += $j }
                continue
            }
            $unknown += $j
        }
        $info = "Last run times:`n" + (($times | ForEach-Object { "  $_" }) -join "`n") + "`n`nJars referenced:`n" + (($jars | ForEach-Object { "  $_" }) -join "`n")
        Add-Finding 'INFO' "$($f.Name) - $($jars.Count) jar(s) referenced" $info
        if ($modrinthOk) { Add-Finding 'INFO' "$($modrinthOk.Count) Modrinth App launcher agent(s) (theseus.jar) - normal for Modrinth" ($modrinthOk -join "`n") }
        if ($modrinthBad) { Add-Finding 'FLAG' "Agent named like Modrinth's theseus.jar but contains extra classes (from prefetch)" ($modrinthBad -join "`n") }
        if ($unknown) { Add-Finding 'WARN' "$($f.Name) loaded jars from outside game/launcher folders" ($unknown -join "`n") }
    }

    # 2. Recently opened jars (shortcuts in Recent)
    $sh = New-Object -ComObject WScript.Shell
    $lnks = Get-ChildItem 'C:\Users\*\AppData\Roaming\Microsoft\Windows\Recent\*.jar.lnk' -Force | Sort-Object LastWriteTime -Descending
    if ($lnks) {
        $list = @(); $odd = @()
        foreach ($l in $lnks) {
            $target = $sh.CreateShortcut($l.FullName).TargetPath
            $line = '{0}  {1}' -f $l.LastWriteTime, $target
            $list += $line
            if ($target -notmatch $Script:KnownJarDirs -or (Test-CheatWord $target)) { $odd += $line }
        }
        Add-Finding 'INFO' "$($lnks.Count) jar(s) opened through Explorer (Recent)" ($list -join "`n")
        if ($odd) { Add-Finding 'WARN' 'Jars opened by double-click from outside game folders' ($odd -join "`n") }
    } else { Add-Finding 'OK' 'No jars in Recent items' }

    # 3. RecentDocs .jar MRU
    $rk = Get-Item 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\RecentDocs\.jar'
    if ($rk) {
        $names = foreach ($v in $rk.GetValueNames()) {
            if ($v -eq 'MRUListEx') { continue }
            $b = $rk.GetValue($v)
            if ($b -is [byte[]]) { ([Text.Encoding]::Unicode.GetString($b) -split "`0")[0] }
        }
        if ($names) { Add-Finding 'INFO' 'RecentDocs .jar list (registry)' ($names -join "`n") }
    }

    # 4. Java crash logs
    $logs = @()
    $logs += Get-ChildItem $env:USERPROFILE -Filter 'hs_err_pid*.log' -Recurse -Depth 4 -File -Force
    if ($logs) {
        $out = foreach ($lg in $logs) {
            $cl = (Select-String -Path $lg.FullName -Pattern '^Command Line:' | Select-Object -First 1).Line
            "{0}  {1}`n    {2}" -f $lg.LastWriteTime, $lg.FullName, $cl
        }
        Add-Finding 'INFO' "$($logs.Count) Java crash log(s) - they show the command line of crashed JVMs" ($out -join "`n")
    }
}

# Decide what a versions\<name> folder is from its <name>.json:
#  vanilla  = official Mojang version (Mojang download URL, normal main class, jar hash matches)
#  loader   = Fabric / Quilt / Forge / NeoForge / OptiFine profile on top of a vanilla version
#  custom   = anything else (unknown main class, no Mojang download, no json)
#  modified = Mojang version whose jar does not match Mojang's published SHA-1
function Get-VersionVerdict([string]$dir) {
    $name = Split-Path $dir -Leaf
    $jsonPath = Join-Path $dir "$name.json"
    if (-not (Test-Path -LiteralPath $jsonPath)) { return [pscustomobject]@{ Kind = 'custom'; Why = 'no version .json' } }
    try { $j = Get-Content -LiteralPath $jsonPath -Raw | ConvertFrom-Json } catch { return [pscustomobject]@{ Kind = 'custom'; Why = 'unreadable version .json' } }
    $loaderMain = '(?i)net\.fabricmc|org\.quiltmc|cpw\.mods|net\.minecraftforge|net\.neoforged|launchwrapper|optifine'
    if ($j.inheritsFrom) {
        if ($j.mainClass -match $loaderMain -or -not $j.mainClass) { return [pscustomobject]@{ Kind = 'loader'; Why = "on top of $($j.inheritsFrom)" } }
        return [pscustomobject]@{ Kind = 'custom'; Why = "unknown main class $($j.mainClass)" }
    }
    if ($j.mainClass -match $loaderMain) { return [pscustomobject]@{ Kind = 'loader'; Why = '' } }
    $url = [string]$j.downloads.client.url
    if ($j.mainClass -ne 'net.minecraft.client.main.Main' -or $url -notmatch '^https://(piston-data|launcher)\.mojang\.com/') {
        return [pscustomobject]@{ Kind = 'custom'; Why = "main class $($j.mainClass), download $url" }
    }
    $jar = Join-Path $dir "$name.jar"
    $want = [string]$j.downloads.client.sha1
    if ($want -and (Test-Path -LiteralPath $jar)) {
        $have = (Get-FileHash -LiteralPath $jar -Algorithm SHA1).Hash
        if ($have -ne $want.ToUpper()) { return [pscustomobject]@{ Kind = 'modified'; Why = "jar SHA-1 $have, Mojang's is $($want.ToUpper())" } }
        return [pscustomobject]@{ Kind = 'vanilla'; Why = 'jar hash verified' }
    }
    return [pscustomobject]@{ Kind = 'vanilla'; Why = 'jar not downloaded' }
}

# ---------------------------------------------------------------------
#  Mods folder detection - vanilla launcher, Prism/MultiMC, Modrinth, CurseForge,
#  and third-party clients (Lunar, Feather, NoRisk, Dawn, Leaf, Fast Client, Badlion...)
# ---------------------------------------------------------------------
$Script:ClientDirPattern = '(?i)^\.?(minecraft|lunarclient|feather|norisk|dawn|leaf|fast.?client|badlion|salwyrr|prism|multimc|polymc|atlauncher|gdlauncher|modrinth|curseforge|tlauncher|sklauncher|labymod|silent|essential|pvplounge|meteor)'
$Script:SkipDirs = '(?i)^(saves|libraries|assets|jre|runtime|java|cache|caches|logs|crash-reports|screenshots|resourcepacks|shaderpacks|texturepacks|natives|webcache|blob_storage|GPUCache|Code Cache|node_modules|backups|replay_recordings|\.git)$'

# Folders that directly hold .jar files and sit inside a folder whose name ends in "mods"
function Find-ModJarDirs([string]$Root, [int]$MaxDepth = 7) {
    $found = New-Object System.Collections.Generic.List[string]
    if (-not $Root -or -not (Test-Path -LiteralPath $Root -PathType Container)) { return $found }
    $queue = New-Object System.Collections.Generic.Queue[object]
    $queue.Enqueue(@($Root, 0, ((Split-Path $Root -Leaf) -match '(?i)mods$')))
    $seen = 0
    while ($queue.Count -gt 0 -and $seen -lt 4000) {
        $item = $queue.Dequeue(); $dir = $item[0]; $depth = $item[1]; $inMods = $item[2]; $seen++
        if ($inMods) {
            $hasJar = @(Get-ChildItem -LiteralPath $dir -Filter *.jar -File -Force -ErrorAction SilentlyContinue | Select-Object -First 1)
            if ($hasJar) { $found.Add($dir) }
        }
        if ($depth -ge $MaxDepth) { continue }
        foreach ($sub in @(Get-ChildItem -LiteralPath $dir -Directory -Force -ErrorAction SilentlyContinue)) {
            if ($sub.Name -match $Script:SkipDirs) { continue }
            if ($sub.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            $queue.Enqueue(@($sub.FullName, ($depth + 1), ($inMods -or ($sub.Name -match '(?i)mods$'))))
        }
    }
    return $found
}

# Cut a path found inside a command line back until it exists (handles spaces in paths)
function Resolve-CmdPath([string]$p) {
    $p = $p.Trim().Trim('"').TrimEnd('\')
    for ($i = 0; $i -lt 12 -and $p; $i++) {
        if (Test-Path -LiteralPath $p) { return $p }
        $cut = $p.LastIndexOf(' ')
        if ($cut -lt 3) { return $null }
        $p = $p.Substring(0, $cut).TrimEnd('\')
    }
    return $null
}

# The client's own top folder for a path, e.g. C:\Users\x\.lunarclient or %APPDATA%\.feather
function Get-ClientRoot([string]$p) {
    foreach ($base in @($env:APPDATA, $env:LOCALAPPDATA, $env:USERPROFILE, $env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if (-not $base) { continue }
        $b = $base.TrimEnd('\') + '\'
        if ($p.StartsWith($b, [StringComparison]::OrdinalIgnoreCase)) {
            $rest = $p.Substring($b.Length)
            $first = ($rest -split '\\')[0]
            if ($first -and $first -notmatch '(?i)^(AppData|Local|Roaming|Desktop|Documents|Downloads|OneDrive.*|Temp)$') { return Join-Path $base $first }
        }
    }
    return $null
}

# Returns candidate mods folders, best first. Each: Path, Why, Score, Running, NewestJar
function Get-ModsCandidates {
    $cands = @{}
    function Add-Cand([string]$path, [string]$why, [int]$score, [bool]$running) {
        if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Container)) { return }
        $key = $path.TrimEnd('\').ToLower()
        if ($cands.ContainsKey($key)) {
            $c = $cands[$key]; $c.Score += $score; if ($running) { $c.Running = $true }
            if ($c.Why -notmatch [regex]::Escape($why)) { $c.Why += "; $why" }
            return
        }
        $newest = Get-ChildItem -LiteralPath $path -Filter *.jar -File -Force -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        $cands[$key] = [pscustomobject]@{ Path = $path.TrimEnd('\'); Why = $why; Score = $score; Running = $running
                                         NewestJar = $(if ($newest) { $newest.LastWriteTime } else { [datetime]::MinValue }) }
    }

    $procs = @(Get-CimInstance Win32_Process -Filter "Name like 'java%'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine })
    foreach ($proc in $procs) {
        $cl = [string]$proc.CommandLine
        if ($cl -notmatch '(?i)minecraft|fabric|forge|quilt|lunar|feather|norisk|dawn|leaf|badlion|--gameDir|--version|ichor') { continue }
        $roots = @{}
        # 1) --gameDir
        $m = [regex]::Match($cl, '--gameDir\s+("([^"]+)"|(\S+))')
        if ($m.Success) {
            $gd = if ($m.Groups[2].Success) { $m.Groups[2].Value } else { $m.Groups[3].Value }
            foreach ($d in (Find-ModJarDirs (Join-Path $gd 'mods') 3)) { Add-Cand $d "running game's --gameDir (PID $($proc.ProcessId))" 50 $true }
            $r = Get-ClientRoot $gd; if ($r) { $roots[$r] = 1 }
        }
        # 2) every path on the command line: mod jars passed directly (Lunar --ichorExternalFiles, classpath, -Dfabric.addMods...)
        foreach ($pm in [regex]::Matches($cl, '[A-Za-z]:\\(?:(?!\s+--?[A-Za-z])[^"<>|\r\n,;*?=:])+')) {
            $p = Resolve-CmdPath $pm.Value
            if (-not $p) { continue }
            if ($p -match '(?i)\.jar$') {
                $dir = Split-Path $p -Parent
                if ($dir -match '(?i)\\[^\\]*mods(\\|$)' -and $dir -notmatch '(?i)\\libraries\\') {
                    Add-Cand $dir "mod jar loaded by the running game (PID $($proc.ProcessId))" 100 $true
                }
            }
            $r = Get-ClientRoot $p; if ($r) { $roots[$r] = 1 }
        }
        # 3) the java.exe's own location (clients ship their own Java inside their folder)
        if ($proc.ExecutablePath) { $r = Get-ClientRoot $proc.ExecutablePath; if ($r) { $roots[$r] = 1 } }
        # 4) search the running client's folders. These only count as the running instance
        #    when the command line gave no direct hint (otherwise every profile of the launcher would).
        $direct = @($cands.Values | Where-Object Running).Count
        foreach ($root in $roots.Keys) {
            if ($root -match '(?i)\\(Java|Eclipse Adoptium|Microsoft|Common Files|WindowsApps)$') { continue }
            foreach ($d in (Find-ModJarDirs $root 7)) { Add-Cand $d "inside running client folder $(Split-Path $root -Leaf)" 10 ($direct -eq 0) }
        }
    }

    # Nothing running (or nothing found from it): every known launcher/client folder
    if (-not ($cands.Values | Where-Object Running)) {
        foreach ($base in @($env:APPDATA, $env:LOCALAPPDATA, $env:USERPROFILE)) {
            if (-not $base) { continue }
            foreach ($d in @(Get-ChildItem -LiteralPath $base -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $Script:ClientDirPattern })) {
                foreach ($md in (Find-ModJarDirs $d.FullName 7)) { Add-Cand $md "found in $($d.Name)" 1 $false }
            }
        }
        foreach ($md in (Find-ModJarDirs (Join-Path $env:USERPROFILE 'curseforge\minecraft\Instances') 3)) { Add-Cand $md 'found in CurseForge' 1 $false }
    }
    return @($cands.Values | Sort-Object @{ Expression = 'Score'; Descending = $true }, @{ Expression = 'NewestJar'; Descending = $true })
}

function Test-Mods {
    Add-Section 'Mods folders'
    $cands = @(Get-ModsCandidates)
    $running = @($cands | Where-Object Running)
    if ($running) {
        foreach ($c in $running) { Add-Finding 'INFO' "Running instance mods folder: $($c.Path)" $c.Why }
        $dirs = @($running | ForEach-Object Path)
        $rest = @($cands | Where-Object { -not $_.Running })
        if ($rest) {
            Add-Finding 'INFO' "$($rest.Count) other mods folder(s) in the same launcher - not loaded by the running game, not analyzed below" (($rest | ForEach-Object { '{0}   newest jar: {1}' -f $_.Path, $(if ($_.NewestJar -gt [datetime]::MinValue) { $_.NewestJar } else { '-' }) }) -join "`n")
        }
    } else {
        $javaUp = @(Get-CimInstance Win32_Process -Filter "Name like 'java%'" -ErrorAction SilentlyContinue)
        if ($javaUp) { Add-Finding 'WARN' 'Java is running but its mods folder could not be worked out - checking every known mods folder' }
        else { Add-Finding 'INFO' 'Minecraft is not running - checking every known mods folder instead of just the launched one' }
        $dirs = @($cands | ForEach-Object Path)
    }
    $dirs = $dirs | Where-Object { $_ -and (Test-Path $_) } | Sort-Object -Unique
    if (-not $dirs) { Add-Finding 'INFO' 'No mods folders found'; return }
    $since = (Get-Date).AddHours(-$Script:RecentHrs)
    foreach ($dir in $dirs) {
        $files = @(Get-ChildItem $dir -Force -File -Recurse -Depth 1)
        $jars = @($files | Where-Object Extension -eq '.jar')
        $folder = Get-Item $dir -Force
        Add-Finding 'INFO' ("{0} - {1} jar(s), folder modified {2}" -f $dir, $jars.Count, $folder.LastWriteTime) (($jars | Sort-Object LastWriteTime -Descending | ForEach-Object { '{0}  {1,10:N0} KB  {2}' -f $_.LastWriteTime, ($_.Length / 1KB), $_.Name }) -join "`n")
        $new = @($files | Where-Object { $_.LastWriteTime -gt $since -or $_.CreationTime -gt $since })
        if ($new) { Add-Finding 'WARN' "Files added or changed in the last $($Script:RecentHrs)h" (($new | ForEach-Object { '{0}  {1}' -f $_.LastWriteTime, $_.Name }) -join "`n") }
        # Java leftover temp copies (zipfstmp*.tmp): open each and see which mod it is
        $zipfs = @($files | Where-Object { $_.Name -match '^zipfstmp\d+\.tmp$' })
        if ($zipfs) {
            $present = @{}
            foreach ($j in $jars) { $mi = Get-JarModInfo $j.FullName; if ($mi -and $mi.Id) { $present[$mi.Id.ToLower()] = $j.Name } }
            $okList = @(); $gone = @(); $unknown = @()
            foreach ($z in $zipfs) {
                $mi = Get-JarModInfo $z.FullName
                $when = $z.LastWriteTime
                if (-not $mi) { $unknown += ('{0}  {1}  (not a readable jar - inspect manually)' -f $when, $z.Name); continue }
                if (-not $mi.Id) { $unknown += ('{0}  {1}  no mod metadata, packages: {2}' -f $when, $z.Name, ($mi.Packages -join ', ')); continue }
                $label = '{0} {1}' -f $mi.Id, $mi.Version
                if ($present.ContainsKey($mi.Id.ToLower())) { $okList += ('{0}  {1}  -> {2} (still installed as {3})' -f $when, $z.Name, $label, $present[$mi.Id.ToLower()]) }
                else { $gone += ('{0}  {1}  -> {2} ({3}) - NOT in the folder anymore' -f $when, $z.Name, $label, $mi.Name) }
            }
            if ($okList) { Add-Finding 'INFO' "$($okList.Count) Java temp copies (zipfstmp) of mods that are still installed - harmless leftovers" ($okList -join "`n") }
            if ($gone) { Add-Finding 'WARN' 'Java temp copies of mods that are no longer in the folder - find out what these were' ($gone -join "`n") }
            if ($unknown) { Add-Finding 'WARN' 'Java temp copies that are not normal mods - open them and check the packages' ($unknown -join "`n") }
        }
        $other = @($files | Where-Object { $_.Extension -notin '.jar', '.disabled', '.json', '.toml', '.txt', '.cfg', '.properties', '.index' -and $_.Name -notmatch '^zipfstmp\d+\.tmp$' })
        if ($other) { Add-Finding 'WARN' 'Non-jar files in the mods folder' (($other | ForEach-Object FullName) -join "`n") }
        $hidden = @(Get-ChildItem $dir -Force -Recurse -Depth 2 | Where-Object { $_.Attributes -match 'Hidden|System' })
        if ($hidden) { Add-Finding 'FLAG' 'Hidden files or folders inside the mods folder' (($hidden | ForEach-Object FullName) -join "`n") }
        $kw = @($files | Where-Object { Test-CheatWord $_.Name })
        if ($kw) { Add-Finding 'WARN' 'Mod file names matching the keyword list' (($kw | ForEach-Object Name) -join "`n") }
    }
    # Game versions (a client can be installed as a "version" instead of a mod).
    # Judged by the version's own .json + jar, not by its name, so new Mojang
    # names (26.1-snapshot-5, April Fools versions...) need no list.
    $checked = @()
    $runningJava = @(Get-CimInstance Win32_Process -Filter "Name like 'java%'")
    foreach ($proc in $runningJava) {
        $cl = [string]$proc.CommandLine
        foreach ($m in [regex]::Matches($cl, '([A-Za-z]:\\[^;"]*?\\versions\\([^\\;"]+))\\\2\.jar', 'IgnoreCase')) {
            $checked += $m.Groups[1].Value
        }
    }
    $checked = @($checked | Sort-Object -Unique)
    if ($checked) {
        Add-Finding 'INFO' 'Checking only the game version(s) the running Minecraft was launched with' ($checked -join "`n")
        $toCheck = $checked
    } else {
        $vdir = Join-Path $env:APPDATA '.minecraft\versions'
        $toCheck = @(Get-ChildItem $vdir -Directory -Force | ForEach-Object FullName)
        if ($runningJava) { Add-Finding 'INFO' 'Could not tell which version the running game uses - checking every folder in .minecraft\versions' }
        elseif ($toCheck) { Add-Finding 'INFO' 'Minecraft is not running - checking every folder in .minecraft\versions' }
    }
    $okList = @(); $custom = @(); $modified = @()
    foreach ($vd in $toCheck) {
        $r = Get-VersionVerdict $vd
        $line = '{0}  [{1}]  {2}' -f (Get-Item -LiteralPath $vd -Force).LastWriteTime, $r.Kind, $vd
        if ($r.Why) { $line += "   - $($r.Why)" }
        switch ($r.Kind) {
            'modified' { $modified += $line }
            'custom'   { $custom += $line }
            default    { $okList += $line }
        }
    }
    if ($okList) { Add-Finding 'INFO' "$($okList.Count) official Mojang or mod-loader version(s)" ($okList -join "`n") }
    if ($custom) { Add-Finding 'WARN' 'Custom versions in the versions folder - not an official Mojang version or a known mod loader' ($custom -join "`n") }
    if ($modified) { Add-Finding 'FLAG' 'Modified Minecraft jar - does not match the hash Mojang published for that version' ($modified -join "`n") }
    Add-Finding 'INFO' 'Run [M] Yarp mod analyzer for a full analysis of the jars themselves'
}

function Test-Extra {
    Add-Section 'Startup entries, autoclicker natives, USB devices'
    # Startup entries (autoclickers and loaders often start with Windows)
    $entries = @()
    foreach ($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce',
                   'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce',
                   'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run') {
        $item = Get-Item $k
        if (-not $item) { continue }
        foreach ($n in $item.GetValueNames()) { $entries += [pscustomobject]@{ Where = $k; Name = $n; Cmd = [string]$item.GetValue($n) } }
    }
    foreach ($f in @([Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup'))) {
        Get-ChildItem $f -Force -File | Where-Object Name -ne 'desktop.ini' | ForEach-Object { $entries += [pscustomobject]@{ Where = $f; Name = $_.Name; Cmd = $_.FullName } }
    }
    if ($entries) {
        Add-Finding 'INFO' "$($entries.Count) startup entries" (($entries | ForEach-Object { '{0} = {1}' -f $_.Name, $_.Cmd }) -join "`n")
        $odd = @($entries | Where-Object { (Test-CheatWord "$($_.Name) $($_.Cmd)") -or $_.Cmd -match '(?i)\.ahk|autohotkey|\.jar|javaw|\\temp\\|\\downloads\\|powershell.*-enc' })
        if ($odd) { Add-Finding 'WARN' 'Startup entries worth checking' (($odd | ForEach-Object { '{0} = {1}' -f $_.Name, $_.Cmd }) -join "`n") }
    }

    # JNativeHook / JNA natives left in Temp by Java autoclickers
    $natives = @(Get-ChildItem $env:TEMP -Recurse -Depth 2 -Force -File -Filter '*JNativeHook*')
    if ($natives) { Add-Finding 'WARN' 'JNativeHook files in Temp - left behind by Java programs that hook the mouse/keyboard (common in Java autoclickers)' (($natives | ForEach-Object { '{0}  {1}' -f $_.LastWriteTime, $_.FullName }) -join "`n") }
    else { Add-Finding 'OK' 'No JNativeHook leftovers in Temp' }

    # USB storage devices ever connected (cheats are sometimes run from a USB stick)
    $usb = @(Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Enum\USBSTOR' | ForEach-Object {
        Get-ChildItem $_.PSPath | ForEach-Object { (Get-ItemProperty $_.PSPath).FriendlyName }
    } | Where-Object { $_ } | Sort-Object -Unique)
    if ($usb) { Add-Finding 'INFO' "$($usb.Count) USB storage device(s) have been connected to this PC - check BAM/Prefetch for anything run from a non-C: drive" ($usb -join "`n") }
    $removable = @([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Removable' -and $_.IsReady })
    if ($removable) { Add-Finding 'WARN' "Removable drive(s) plugged in right now: $(($removable | ForEach-Object Name) -join ', ')" }
}

function Test-Misc {
    Add-Section 'Defender, recycle bin, recent files, running software'
    # Defender exclusions
    $mp = Get-MpPreference
    if ($mp) {
        $ex = @()
        $ex += $mp.ExclusionPath | Where-Object { $_ -and $_ -notmatch '(?i)^C:\\SSTools\\?$' -and $_ -ne $Script:ToolDir }
        $ex += $mp.ExclusionProcess | ForEach-Object { "process: $_" }
        $ex += $mp.ExclusionExtension | ForEach-Object { "extension: $_" }
        $ex = $ex | Where-Object { $_ }
        if ($ex) {
            $lvl = 'WARN'; if (($ex -join ' ') -match '(?i)minecraft|\.jar|jar$|javaw|appdata|temp|downloads') { $lvl = 'FLAG' }
            Add-Finding $lvl 'Windows Defender exclusions set (cheats often add these)' ($ex -join "`n")
        } else { Add-Finding 'OK' 'No Defender exclusions (other than SS tools)' }
        $st = Get-MpComputerStatus
        if ($st -and -not $st.RealTimeProtectionEnabled) { Add-Finding 'WARN' 'Defender real-time protection is off (normal if another antivirus is installed)' }
    }

    # Recycle bin
    $shell = New-Object -ComObject Shell.Application
    $rb = $shell.Namespace(10)
    if ($rb) {
        $items = @()
        foreach ($i in $rb.Items()) {
            if ($i.Name -match '(?i)\.(jar|exe|dll|ahk|bat|ps1)$' -or $i.Path -match '(?i)\.(jar|exe|dll|ahk|bat|ps1)$') {
                $items += ('{0}  {1}' -f $i.ExtendedProperty('System.Recycle.DateDeleted'), $i.Name)
            }
        }
        if ($items) { Add-Finding 'WARN' 'Executables/jars/scripts in the Recycle Bin' ($items -join "`n") }
        else { Add-Finding 'OK' 'No jars or executables in the Recycle Bin' }
    }

    # Recent executables in Downloads / Desktop / Temp
    $since = (Get-Date).AddHours(-$Script:RecentHrs)
    $places = @((Join-Path $env:USERPROFILE 'Downloads'), [Environment]::GetFolderPath('Desktop'), $env:TEMP)
    $recent = foreach ($p in $places) {
        Get-ChildItem $p -Recurse -Depth 2 -File -Force -Include *.jar, *.exe, *.dll, *.ahk, *.bat, *.ps1, *.vbs |
            Where-Object { $_.LastWriteTime -gt $since -or $_.CreationTime -gt $since }
    }
    if ($recent) {
        $kw = @($recent | Where-Object { Test-CheatWord $_.FullName })
        Add-Finding 'INFO' "Jars/executables/scripts created or changed in Downloads, Desktop or Temp in the last $($Script:RecentHrs)h" (($recent | Sort-Object LastWriteTime -Descending | ForEach-Object { '{0}  {1}' -f $_.LastWriteTime, $_.FullName }) -join "`n")
        if ($kw) { Add-Finding 'WARN' 'Recent files with suspicious names' (($kw | ForEach-Object FullName) -join "`n") }
    }

    # Running software
    $procs = Get-Process | Select-Object Name, Id, Path -Unique
    $sus = @()
    foreach ($p in $procs) {
        $w = Test-CheatWord "$($p.Name) $($p.Path)"
        if ($w) { $sus += "$($p.Name) (PID $($p.Id)) $($p.Path)   matched '$w'" }
        elseif ($p.Name -match '(?i)autohotkey|^ahk|macro|tinytask|jitbit|pulover') { $sus += "$($p.Name) (PID $($p.Id)) $($p.Path)   macro/automation software" }
        elseif ($p.Name -match '(?i)^bloody\d*$|bloody7') { $sus += "$($p.Name) (PID $($p.Id))   Bloody mouse software (heavy macro support)" }
    }
    if ($sus) { Add-Finding 'WARN' 'Running programs worth asking about' ($sus -join "`n") }
    else { Add-Finding 'OK' 'No running clickers, macro tools or keyword matches' }
    $mice = @($procs | Where-Object { $_.Name -match '(?i)razer|synapse|lghub|logi|steelseries|corsair|icue|glorious|roccat|swarm|hyperx|ngenuity' } | ForEach-Object Name | Sort-Object -Unique)
    if ($mice) { Add-Finding 'INFO' "Mouse/peripheral software running (check for macros): $($mice -join ', ')" }

    # Windows excluded from screen capture (SetWindowDisplayAffinity): a menu/overlay the screenshare never shows
    if (-not ('SSWda' -as [type])) {
        Add-Type -TypeDefinition 'using System;using System.Runtime.InteropServices;public class SSWda{public delegate bool P(IntPtr h,IntPtr l);[DllImport("user32")]public static extern bool EnumWindows(P p,IntPtr l);[DllImport("user32")]public static extern bool GetWindowDisplayAffinity(IntPtr h,out uint a);[DllImport("user32")]public static extern int GetWindowThreadProcessId(IntPtr h,out int p);}'
    }
    if ('SSWda' -as [type]) {
        $global:SSWdaHits = @(); $global:SSWdaCount = 0
        [void][SSWda]::EnumWindows({ param($h, $l)
            $global:SSWdaCount++
            $a = [uint32]0
            if ([SSWda]::GetWindowDisplayAffinity($h, [ref]$a) -and $a -ne 0) {
                $wp = 0; [void][SSWda]::GetWindowThreadProcessId($h, [ref]$wp)
                $global:SSWdaHits += ('PID {0}  affinity {1}  {2}' -f $wp, $a, (Get-Process -Id $wp).Path)
            }
            $true }, [IntPtr]::Zero)
        $hits = @($global:SSWdaHits | Sort-Object -Unique)
        if ($hits) { Add-Finding 'FLAG' 'Windows hidden from screen capture - they do not show on the screenshare (password managers and DRM video also do this; check each)' ($hits -join "`n") }
        else { Add-Finding 'OK' "No windows hidden from screen capture ($($global:SSWdaCount) windows checked)" }
    }
}

function Test-ExecHistory {
    Add-Section 'Execution history without prefetch (PCA, UserAssist, MuiCache)'
    $since = (Get-Date).AddDays(-30)
    $skip = '(?i)^[A-Za-z]:\\Windows\\|\\Program Files( \(x86\))?\\|\\WindowsApps\\'

    # PCA (Windows 11 22H2+): one line per launched program, times in UTC. Written even when SysMain is off.
    $pca = 'C:\Windows\appcompat\pca\PcaAppLaunchDic.txt'
    if (Test-Path $pca) {
        $rows = @()
        foreach ($l in Get-Content $pca) {
            $parts = $l -split '\|'
            if ($parts.Count -lt 2) { continue }
            $t = [datetime]::MinValue
            if (-not [datetime]::TryParse($parts[1], [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$t)) { continue }
            if ($t -lt $since -or $parts[0] -match $skip) { continue }
            $rows += [pscustomobject]@{ Time = $t; Path = $parts[0] }
        }
        $rows = @($rows | Sort-Object Time -Descending)
        Add-Finding 'INFO' "PCA: $($rows.Count) program launch(es) outside Windows/Program Files in the last 30 days (local time)" (($rows | ForEach-Object { '{0}  [{1}]  {2}' -f $_.Time, $(if (Test-Path -LiteralPath $_.Path) { 'exists' } else { 'deleted' }), $_.Path }) -join "`n")
        $odd = @($rows | Where-Object { (Test-CheatWord $_.Path) -or ((Test-OddPath $_.Path) -and -not (Test-Path -LiteralPath $_.Path)) -or ($_.Path -match '(?i)\\javaw?\.exe$' -and $_.Path -notmatch $Script:KnownJarDirs) })
        if ($odd) { Add-Finding 'WARN' 'PCA launches worth asking about (suspicious name, deleted from an odd folder, or Java outside a launcher)' (($odd | ForEach-Object { '{0}  {1}' -f $_.Time, $_.Path }) -join "`n") }
        else { Add-Finding 'OK' 'Nothing suspicious in PCA launches' }
    } else { Add-Finding 'INFO' 'PCA launch log not present (Windows 10 or older Windows 11)' }

    # UserAssist: programs started from Explorer/Start menu, ROT13 names, last-run time + run count
    $ua = @()
    foreach ($k in Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\UserAssist') {
        $key = Get-Item "$($k.PSPath)\Count"
        if (-not $key) { continue }
        foreach ($v in $key.GetValueNames()) {
            $b = $key.GetValue($v)
            if ($b -isnot [byte[]] -or $b.Length -lt 68) { continue }
            $ft = [BitConverter]::ToInt64($b, 60)
            if ($ft -le 0) { continue }
            $t = [DateTime]::FromFileTime($ft)
            if ($t -lt $since) { continue }
            $name = -join ($v.ToCharArray() | ForEach-Object { $c = [int]$_; if ($c -ge 65 -and $c -le 90) { [char](($c - 52) % 26 + 65) } elseif ($c -ge 97 -and $c -le 122) { [char](($c - 84) % 26 + 97) } else { $_ } })
            $ua += [pscustomobject]@{ Time = $t; Runs = [BitConverter]::ToInt32($b, 4); Name = $name }
        }
    }
    if ($ua) {
        $ua = @($ua | Sort-Object Time -Descending)
        Add-Finding 'INFO' "UserAssist: $($ua.Count) program(s) started from Explorer/Start in the last 30 days" (($ua | ForEach-Object { '{0}  {1,4} runs  {2}' -f $_.Time, $_.Runs, $_.Name }) -join "`n")
        $odd = @($ua | Where-Object { (Test-CheatWord $_.Name) -or ($_.Name -match '^[A-Za-z]:\\' -and (Test-OddPath $_.Name)) })
        if ($odd) { Add-Finding 'WARN' 'UserAssist entries worth asking about (suspicious name or run from Downloads/Desktop/Temp)' (($odd | ForEach-Object { '{0}  {1}' -f $_.Time, $_.Name }) -join "`n") }
    }

    # MuiCache: every exe with a GUI that has ever run for this user (no times)
    $mui = Get-Item 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\MuiCache'
    if ($mui) {
        $exes = @()
        foreach ($v in $mui.GetValueNames()) {
            if ($v -notmatch '(?i)^(.+\.exe)\.FriendlyAppName$') { continue }
            $path = $Matches[1]
            if ($path -match $skip) { continue }
            $exes += [pscustomobject]@{ Path = $path; Name = [string]$mui.GetValue($v); Exists = (Test-Path -LiteralPath $path) }
        }
        if ($exes) {
            Add-Finding 'INFO' "MuiCache: $($exes.Count) program(s) outside Windows/Program Files that have run at some point" (($exes | ForEach-Object { '[{0}]  {1}   ({2})' -f $(if ($_.Exists) { 'exists' } else { 'deleted' }), $_.Path, $_.Name }) -join "`n")
            $odd = @($exes | Where-Object { (Test-CheatWord "$($_.Path) $($_.Name)") })
            if ($odd) { Add-Finding 'WARN' 'MuiCache programs with suspicious names' (($odd | ForEach-Object { '[{0}]  {1}   ({2})' -f $(if ($_.Exists) { 'exists' } else { 'deleted' }), $_.Path, $_.Name }) -join "`n") }
        }
    }
}

# =====================================================================
#  EXTERNAL TOOLS
# =====================================================================

# =====================================================================
#  FULL SCAN - runs the extra scripts hidden, captures their output into the report
# =====================================================================

# Loaded before each extra script so it runs without stopping for input:
# prompts get automatic answers, grid windows and Notepad are turned into text output.
$Script:Shim = @'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$ProgressPreference = 'SilentlyContinue'
function Clear-Host {}
function Start-Sleep {}
function Read-Host {
    param([Parameter(Position = 0)]$Prompt)
    $p = "$Prompt"
    if ($p -match 'Press Enter|y/N') { return '' }
    return $env:SS_MODS
}
function Out-GridView {
    param([switch]$PassThru, [string]$Title)
    $input | Format-List | Out-String -Width 400 | Write-Host
}
function Start-Process {
    param([Parameter(Position = 0)]$FilePath, [Parameter(Position = 1)]$ArgumentList)
    foreach ($a in @($ArgumentList)) {
        if ($a -and (Test-Path -LiteralPath $a -PathType Leaf)) { Write-Host (Get-Content -LiteralPath $a -Raw) }
    }
}
'@

# Read a file another process may still have open for writing
function Read-SharedText([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    try {
        $fs = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite, Delete')
        $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)
        $t = $sr.ReadToEnd(); $sr.Close(); return $t
    } catch { return '' }
}

function Invoke-CapturedScript([string]$Title, [string]$Url, [int]$TimeoutSec = 240) {
    $dir = Join-Path $env:TEMP 'AutoSS_full'
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $id     = [guid]::NewGuid().ToString('N').Substring(0, 8)
    $runner = Join-Path $dir "run_$id.ps1"
    $out    = Join-Path $dir "out_$id.txt"
    $err    = Join-Path $dir "err_$id.txt"
    $in     = Join-Path $dir 'empty.txt'
    [IO.File]::WriteAllText($in, '')
    $body = $Script:Shim + "`nSet-Location -LiteralPath `$env:USERPROFILE`nInvoke-Expression (Invoke-RestMethod '$Url' -UseBasicParsing)`n"
    [IO.File]::WriteAllText($runner, $body, (New-Object Text.UTF8Encoding $true))

    Write-Host "Running $Title (hidden, up to $([int]($TimeoutSec / 60)) min)..." -ForegroundColor DarkGray
    $timedOut = $false
    $p = Start-Process powershell.exe -PassThru -WindowStyle Hidden `
        -ArgumentList '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', "`"$runner`"" `
        -RedirectStandardInput $in -RedirectStandardOutput $out -RedirectStandardError $err
    if (-not $p) { return [pscustomobject]@{ Text = ''; TimedOut = $false } }
    # Poll instead of WaitForExit so the time limit always applies, and show that it's still working
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while (Get-Process -Id $p.Id -ErrorAction SilentlyContinue) {
        # Scripts that end with "Press any key" wait forever in a hidden window - their work is done, so stop them
        $tail = Read-SharedText $out
        if ($tail.Length -gt 300) { $tail = $tail.Substring($tail.Length - 300) }
        if ($tail -match '(?i)press any key|press enter to (exit|close|quit)') {
            Start-Sleep -Seconds 1
            & taskkill.exe /T /F /PID $p.Id 2>&1 | Out-Null
            break
        }
        if ($sw.Elapsed.TotalSeconds -ge $TimeoutSec) {
            & taskkill.exe /T /F /PID $p.Id 2>&1 | Out-Null   # stop the helper and anything it started
            $timedOut = $true
            break
        }
        Start-Sleep -Seconds 2
        if ([int]$sw.Elapsed.TotalSeconds % 30 -lt 2) { Write-Host ("  ...still running ({0:N0}s)" -f $sw.Elapsed.TotalSeconds) -ForegroundColor DarkGray }
    }
    Write-Host ("  finished in {0:N0}s{1}" -f $sw.Elapsed.TotalSeconds, $(if ($timedOut) { ' (time limit reached, stopped)' } else { '' })) -ForegroundColor DarkGray
    Start-Sleep -Milliseconds 500

    $text = Read-SharedText $out
    # drop colour codes and box/braille art so the report stays readable
    $text = $text -replace "\x1b\[[0-9;]*[A-Za-z]", '' -replace '[\u2500-\u259F\u2800-\u28FF]', ''
    $lines = @($text -split "\r?\n" | ForEach-Object { $_.TrimEnd() } | Where-Object { $_.Trim() })
    if ($lines.Count -gt 400) { $lines = @($lines[0..399]) + "... ($($lines.Count - 400) more lines cut)" }
    Remove-Item -LiteralPath $runner, $out, $err -Force -ErrorAction SilentlyContinue
    return [pscustomobject]@{ Text = ($lines -join "`n"); TimedOut = $timedOut }
}

function Invoke-FullScan {
    Write-Host ''
    $mods = Read-Host '  Mods folder for the mod analyzers (press Enter to find it automatically)'
    $env:SS_MODS = "$mods".Trim().Trim('"')
    if (-not $env:SS_MODS) {
        Write-Host '  Looking for the mods folder of the running game/client...' -ForegroundColor DarkGray
        $cands = @(Get-ModsCandidates)
        if ($cands) {
            $env:SS_MODS = $cands[0].Path
            $src = if ($cands[0].Running) { 'running game' } else { 'Minecraft not running - newest mods folder found' }
            Write-Host "  Using ($src): $($env:SS_MODS)" -ForegroundColor Green
            Write-Host "    why: $($cands[0].Why)" -ForegroundColor DarkGray
            $others = @($cands | Select-Object -Skip 1 -First 6)
            if ($others) {
                Write-Host '  Other mods folders found (checked in the Mods section; rerun M/H with one of these if needed):' -ForegroundColor DarkGray
                $others | ForEach-Object { Write-Host "    $($_.Path)" -ForegroundColor DarkGray }
            }
        } else {
            Write-Host '  No mods folder found - the mod analyzers will report an invalid path.' -ForegroundColor DarkYellow
        }
    }

    foreach ($k in $Script:Checks.Keys) { & $Script:Checks[$k].Fn }

    $extras = @(
        @{ Title = 'Mod analyzer (Yarp)';   Url = $Script:Url.ModAnalyzer; Timeout = 600
           KnownFalse = '(?i)puzzles ?lib|herobot|better ?hitreg|simple voice chat|crystal optimizer|view ?model|polyplus|poly\+|screencapper|smartsearch|chunky'
           Flag = 'CHEAT MOD DETECTED';     FlagText = 'Cheat mod detected by Yarp mod analyzer'
           FalseFlag = '! May be a false flag'; FalseFlagText = 'Yarp flagged a mod but marked it as a possible false flag - check it yourself'
           Warn = 'TAMPERED MOD|DISALLOWED MOD DETECTED'; WarnText = 'Yarp mod analyzer found tampered or disallowed mods' }
        @{ Title = 'Mod analyzer (Habibi)'; Url = $Script:Url.HabibiAnalyzer; Timeout = 420
           Flag = '\{ Cheat Mods \}';       FlagText = 'Cheat mod detected by Habibi mod analyzer'
           Fail = 'Invalid Path';           FailText = 'Habibi mod analyzer did not run: mods folder not found - run [H] and paste the path' }
        @{ Title = 'Doomsday client finder'; Url = $Script:Url.Doomsday
           Flag = 'DOOMSDAY CLIENT FOUND!'; FlagText = 'Doomsday client found'
           FalsePaths = '(?i)\\lib\\security\\public_suffix_list\.dat$' }
        @{ Title = 'Prefetch integrity (Red Lotus)'; Url = "$Script:Repo/RedLotusPrefetchIntegrityAnalyzer.ps1"
           Warn = 'Suspicius PFs';          WarnText = 'Prefetch integrity analyzer flagged prefetch files' }
        @{ Title = 'PowerShell event logs (ShellSearch)'; Url = $Script:Url.ShellSearch
           Warn = 'unique hits';            WarnText = 'ShellSearch found suspicious commands in PowerShell event logs' }
        @{ Title = 'Scheduled tasks, unsigned + suspicious'; Url = $Script:Url.Schedules
           Warn = 'Found \d+ suspicious';   WarnText = 'Unsigned or suspicious scheduled tasks to review' }
    )
    foreach ($x in $extras) {
        Add-Section "Extra: $($x.Title)"
        $limit = 240; if ($x.Timeout) { $limit = $x.Timeout }
        $r = Invoke-CapturedScript $x.Title $x.Url $limit
        if ($r.TimedOut) { Add-Finding 'WARN' "$($x.Title) did not finish in time - run it from the menu" $r.Text; continue }
        if (-not $r.Text) { Add-Finding 'INFO' "$($x.Title) gave no output - run it from the menu to see why"; continue }
        # markers are matched case-sensitively: "No Doomsday Client found" must not match "DOOMSDAY CLIENT FOUND!"
        if ($x.Fail -and $r.Text -cmatch $x.Fail) { Add-Finding 'INFO' $x.FailText $r.Text; continue }
        $flagHits = 0; if ($x.Flag) { $flagHits = ([regex]::Matches($r.Text, $x.Flag)).Count }
        if ($flagHits -gt 0) {
            $falseHits = 0; if ($x.FalseFlag) { $falseHits = ([regex]::Matches($r.Text, [regex]::Escape($x.FalseFlag))).Count }
            # Yarp: flags on known legit mods whose size matches Modrinth are string false flags / rule-dependent
            $known = @()
            if ($x.KnownFalse) {
                foreach ($blk in @($r.Text -split 'CHEAT MOD DETECTED' | Select-Object -Skip 1)) {
                    $blk = ($blk -split 'DISALLOWED MOD|TAMPERED MOD|UNKNOWN MOD')[0]
                    $mn = [regex]::Match($blk, 'Mod:\s*([^\r\n]+)').Groups[1].Value.Trim()
                    if ($blk -match '! May be a false flag' -or ($mn -match $x.KnownFalse -and $blk -match 'Size matches Modrinth')) { $known += $mn }
                }
            }
            # Doomsday: hits that are only known-harmless files (Java's ZIP-format public_suffix_list.dat)
            $onlyFalsePaths = $false
            if ($x.FalsePaths) {
                $paths = @([regex]::Matches($r.Text, '(?im)^\s*([A-Z]:\\[^\r\n]+?)\s*$') | ForEach-Object { $_.Groups[1].Value })
                if ($paths -and -not @($paths | Where-Object { $_ -notmatch $x.FalsePaths })) { $onlyFalsePaths = $true }
            }
            if ($onlyFalsePaths) { Add-Finding 'WARN' "$($x.Title): false positive - the hit is Java's own public_suffix_list.dat (a ZIP-format data file inside a Java runtime)" $r.Text }
            elseif ($known.Count -ge $flagHits) { Add-Finding 'WARN' "Yarp flags are only known false flags or rule-dependent mods (size matches Modrinth): $(($known | Sort-Object -Unique) -join ', ')" $r.Text }
            elseif ($falseHits -ge $flagHits) { Add-Finding 'WARN' $x.FalseFlagText $r.Text }
            else { Add-Finding 'FLAG' $x.FlagText $r.Text }
        }
        elseif ($x.Warn -and $r.Text -cmatch $x.Warn) { Add-Finding 'WARN' $x.WarnText $r.Text }
        else { Add-Finding 'OK' "$($x.Title): nothing flagged" $r.Text }
    }
    Save-Report

    Write-Host ''
    $a = Read-Host '  Open the BAM report (programs run, with signatures) in the browser? [Y/n]'
    if ($a -notmatch '^(n|no)$') { Start-RemoteScript $Script:Url.BamScript 'BAM parser (spokwn)' }
}

function Show-DetectedMods {
    $c = @(Get-ModsCandidates) | Select-Object -First 1
    if ($c) {
        try { Set-Clipboard -Value $c.Path } catch {}
        Write-Host "Mods folder: $($c.Path)  (copied - paste it when the analyzer asks)" -ForegroundColor Green
    } else { Write-Host 'No mods folder found automatically - type the path when the analyzer asks.' -ForegroundColor DarkYellow }
}

function Start-RemoteScript([string]$Url, [string]$Title) {
    Write-Host "Opening $Title in a new window..." -ForegroundColor DarkGray
    $cmd = "`$host.UI.RawUI.WindowTitle = '$Title'; Invoke-Expression (Invoke-RestMethod '$Url')"
    Start-Process powershell -Verb RunAs -ArgumentList '-NoExit', '-ExecutionPolicy', 'Bypass', '-Command', $cmd
}

function Invoke-ExternalTool([string]$key) {
    switch ($key) {
        'S' { Start-RemoteScript $Script:Url.Services 'Services check (lilith)' }
        'M' { Show-DetectedMods; Start-RemoteScript $Script:Url.ModAnalyzer 'Yarp Mod Analyzer' }
        'H' { Show-DetectedMods; Start-RemoteScript $Script:Url.HabibiAnalyzer 'Habibi Mod Analyzer' }
        'D' { Start-RemoteScript $Script:Url.Doomsday 'Doomsday Finder (lilith)' }
        'E' { Start-RemoteScript $Script:Url.ShellSearch 'ShellSearch - PowerShell event logs (lilith)' }
        'T' { Start-RemoteScript $Script:Url.Schedules 'Scheduled tasks, unsigned + suspicious (lilith)' }
        'N' {
            Write-Host 'This CHANGES services (sets them to Automatic and starts them). Run it only after the scan is saved.' -ForegroundColor Yellow
            if ((Read-Host '  Type YES to continue') -eq 'YES') { Start-RemoteScript $Script:Url.ServiceEnabler 'Service Enabler (lilith)' }
        }
        'P' { Start-RemoteScript $Script:Url.PrefetchCheck 'Prefetch integrity (Red Lotus)' }
        'A' { Start-RemoteScript $Script:Url.BamScript 'BAM parser (spokwn) - opens a report in the browser' }
        'C' {
            Remove-Item $Script:ToolDir -Recurse -Force
            Write-Host 'Cleanup done: tools downloaded by Tonytheboi Auto Screenshare were removed.' -ForegroundColor Green
            # Leftover from the old SSTools folder download (removed from this tool)
            if ((Get-MpPreference).ExclusionPath -contains 'C:\SSTools') {
                Remove-MpPreference -ExclusionPath 'C:\SSTools'
                Write-Host 'Also removed an old Defender exclusion for C:\SSTools.' -ForegroundColor Green
            }
        }
    }
}

# =====================================================================
#  MENU
# =====================================================================

$Script:Checks = [ordered]@{
    '2'  = @{ Name = 'System and Minecraft processes'; Fn = { Test-SystemInfo } }
    '3'  = @{ Name = 'Services';                       Fn = { Test-Services } }
    '4'  = @{ Name = 'Secure Boot and boot config';    Fn = { Test-SecureBoot } }
    '5'  = @{ Name = 'Event logs (cleared?)';          Fn = { Test-EventLogs } }
    '6'  = @{ Name = 'PowerShell history';             Fn = { Test-PSHistory } }
    '7'  = @{ Name = 'Prefetch';                       Fn = { Test-Prefetch } }
    '8'  = @{ Name = 'BAM';                            Fn = { Test-BAM } }
    '9'  = @{ Name = 'USN journal (deleted files)';    Fn = { Test-Usn } }
    '10' = @{ Name = 'Executed jars';                  Fn = { Test-Jars } }
    '11' = @{ Name = 'Mods folders';                   Fn = { Test-Mods } }
    '12' = @{ Name = 'Defender, recycle bin, recent files, running software'; Fn = { Test-Misc } }
    '13' = @{ Name = 'Startup entries, autoclicker natives, USB devices';     Fn = { Test-Extra } }
    '14' = @{ Name = 'Execution history without prefetch (PCA, UserAssist, MuiCache)'; Fn = { Test-ExecHistory } }
}

function Show-Menu {
    Clear-Host
    Write-Host "  Welcome to Tonytheboi Auto Screenshare Tool" -ForegroundColor Cyan
    Write-Host "  v$Script:Version" -ForegroundColor DarkGray
    Write-Host '  -------------------------------------------'
    Write-Host '  [0]  FULL SCAN - all checks + mod analyzers + extra scripts, one report' -ForegroundColor Green
    Write-Host '  [1]  Quick scan - built-in checks only + report'
    foreach ($k in $Script:Checks.Keys) { Write-Host ('  [{0}] {1}' -f $k.PadRight(3), $Script:Checks[$k].Name) }
    Write-Host ''
    Write-Host '  External tools' -ForegroundColor Cyan
    Write-Host '  [S]  Services script (lilith)'
    Write-Host '  [M]  Yarp mod analyzer'
    Write-Host '  [H]  Habibi mod analyzer'
    Write-Host '  [D]  Doomsday client finder (lilith)'
    Write-Host '  [E]  ShellSearch - suspicious PowerShell in event logs (lilith)'
    Write-Host '  [T]  Scheduled tasks, unsigned + suspicious (lilith)'
    Write-Host '  [P]  Prefetch integrity check (Red Lotus)'
    Write-Host '  [A]  BAM parser (spokwn) - programs run, opens a report in the browser'
    Write-Host '  [N]  Service Enabler - CHANGES services, run after the scan (lilith)'
    Write-Host '  [C]  Cleanup (remove files left by older versions + old Defender exclusion)'
    Write-Host '  [Q]  Quit'
    Write-Host ''
}

$host.UI.RawUI.WindowTitle = 'Tonytheboi Auto Screenshare'
Clear-Host
Write-Host ''
Write-Host '  ================================================' -ForegroundColor Cyan
Write-Host '    Welcome to Tonytheboi Auto Screenshare Tool' -ForegroundColor Cyan
Write-Host '  ================================================' -ForegroundColor Cyan
Write-Host ''
Start-Sleep -Seconds 2

while ($true) {
    Show-Menu
    $choice = (Read-Host '  Choose').Trim().ToUpper()
    if ($choice -eq 'Q') { break }
    $Script:Report.Clear()
    if ($choice -eq '0') {
        Invoke-FullScan
    } elseif ($choice -eq '1') {
        foreach ($k in $Script:Checks.Keys) { & $Script:Checks[$k].Fn }
        Save-Report
        Write-Host ''
        Write-Host 'Next: run [M] or [H] mod analyzer, then go through the report.' -ForegroundColor Cyan
    } elseif ($Script:Checks.Contains($choice)) {
        & $Script:Checks[$choice].Fn
        Save-Report
    } elseif ('S', 'M', 'H', 'D', 'E', 'T', 'N', 'P', 'A', 'C' -contains $choice) {
        Invoke-ExternalTool $choice
    } else {
        Write-Host 'Unknown option.' -ForegroundColor Yellow
    }
    Write-Host ''
    Read-Host '  Press Enter to return to the menu' | Out-Null
}
