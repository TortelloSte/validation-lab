<#
.SYNOPSIS
  Read-only health scan for Windows PCs. Produces scan.json + report.md.

.DESCRIPTION
  Collects hardware, firmware, storage and event-log facts, then runs a set of
  diagnostic rules on them. Changes nothing on the system.
  Serial numbers, MAC/IP addresses, hostname, user name and event messages are
  never collected. Run as Administrator to also get SSD wear data.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\scripts\scan.ps1

.EXAMPLE
  # Re-run the diagnostic rules on a saved scan, without touching the machine
  powershell -ExecutionPolicy Bypass -File .\scripts\scan.ps1 -FromJson .\scan-win-...\scan.json
#>
[CmdletBinding()]
param(
    [string]$OutDir,
    [string]$FromJson,
    [ValidateRange(1, 365)][int]$Days = 7
)

$ErrorActionPreference = 'Stop'

# Every collector returns $null when it cannot run. Rules must treat $null as
# "not checked", never as "no problem".
function Get-Safe([string]$Name, [scriptblock]$Block) {
    Write-Host "  - $Name"
    try { & $Block } catch { Write-Warning "${Name}: $($_.Exception.Message)"; $null }
}

function Get-EventSummary([hashtable]$Filter) {
    try {
        $ev = @(Get-WinEvent -FilterHashtable $Filter)
    } catch {
        if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*') { $ev = @() } else { throw }
    }
    [ordered]@{
        count = $ev.Count
        times = @($ev | Select-Object -First 10 | ForEach-Object { $_.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss') })
    }
}

function Get-ScanData([int]$Days) {
    $since = (Get-Date).AddDays(-$Days)
    $d = [ordered]@{
        schemaVersion = 1
        scannedAt     = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        days          = $Days
    }
    $d.system = Get-Safe 'system' {
        $cs = Get-CimInstance Win32_ComputerSystem
        $os = Get-CimInstance Win32_OperatingSystem
        [ordered]@{ manufacturer = $cs.Manufacturer; model = $cs.Model; os = $os.Caption; osVersion = $os.Version }
    }
    $d.bios = Get-Safe 'bios' {
        $b = Get-CimInstance Win32_BIOS
        [ordered]@{ version = $b.SMBIOSBIOSVersion; date = $b.ReleaseDate.ToString('yyyy-MM-dd') }
    }
    $d.cpu = Get-Safe 'cpu' {
        $c = @(Get-CimInstance Win32_Processor)[0]
        [ordered]@{ name = $c.Name.Trim(); cores = $c.NumberOfCores; threads = $c.NumberOfLogicalProcessors }
    }
    $d.ram = Get-Safe 'ram' {
        $m = @(Get-CimInstance Win32_PhysicalMemory)
        if (-not $m.Count) { throw 'no memory modules reported' }
        [ordered]@{ modules = @($m | ForEach-Object {
            [ordered]@{ manufacturer = "$($_.Manufacturer)".Trim(); sizeGB = [math]::Round($_.Capacity / 1GB, 1)
                        ratedMTs = $_.Speed; configuredMTs = $_.ConfiguredClockSpeed }
        }) }
    }
    $d.gpu = Get-Safe 'gpu' {
        $smi = Get-Command nvidia-smi -ErrorAction SilentlyContinue
        $nv = @()
        if ($smi) {
            $out = & $smi.Source --query-gpu=name,driver_version,memory.total --format=csv,noheader,nounits
            if ($LASTEXITCODE -eq 0) {
                $nv = @($out | ForEach-Object {
                    $p = $_ -split ',\s*'
                    [ordered]@{ name = $p[0]; driver = $p[1]; vramGB = [math]::Round([double]$p[2] / 1024, 1) }
                })
            }
        }
        # WMI AdapterRAM is capped at 4 GB, so VRAM is only reported via nvidia-smi.
        $other = @(Get-CimInstance Win32_VideoController |
            Where-Object { -not $nv.Count -or $_.Name -notmatch 'NVIDIA' } |
            ForEach-Object { [ordered]@{ name = $_.Name; driver = $_.DriverVersion; vramGB = $null } })
        [ordered]@{ adapters = @($nv + $other) }
    }
    $d.disks = Get-Safe 'disks' {
        [ordered]@{ items = @(Get-PhysicalDisk | ForEach-Object {
            $wear = $null; $temp = $null
            try {
                $r = $_ | Get-StorageReliabilityCounter
                $wear = $r.Wear; $temp = $r.Temperature
            } catch { }
            [ordered]@{ name = $_.FriendlyName; bus = "$($_.BusType)"; sizeGB = [math]::Round($_.Size / 1GB)
                        health = "$($_.HealthStatus)"; wearPct = $wear; tempC = $temp }
        }) }
    }
    $d.volumes = Get-Safe 'volumes' {
        [ordered]@{ items = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Where-Object { $_.Size -gt 0 } | ForEach-Object {
            [ordered]@{ letter = $_.DeviceID; sizeGB = [math]::Round($_.Size / 1GB)
                        freePct = [math]::Round(100 * $_.FreeSpace / $_.Size, 1) }
        }) }
    }
    $d.devices = Get-Safe 'devices' {
        # 22 = disabled by the user, 45 = not currently connected: neither is a fault.
        $bad = @(Get-CimInstance Win32_PnPEntity -Filter 'ConfigManagerErrorCode <> 0 AND ConfigManagerErrorCode <> 22 AND ConfigManagerErrorCode <> 45')
        [ordered]@{ problems = @($bad | ForEach-Object { [ordered]@{ class = "$($_.PNPClass)"; code = $_.ConfigManagerErrorCode } }) }
    }
    $d.unexpectedReboots = Get-Safe 'unexpected reboots' {
        Get-EventSummary @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = $since }
    }
    $d.hardwareErrors = Get-Safe 'hardware errors (WHEA)' {
        Get-EventSummary @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; Level = 1, 2; StartTime = $since }
    }
    $d.fastStartupFailures = Get-Safe 'fast startup failures' {
        Get-EventSummary @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Boot'; Id = 29; StartTime = $since }
    }
    $d
}

function New-Finding([string]$Status, [string]$Check, [string]$Evidence, [string]$Fix = '') {
    [pscustomobject]@{ status = $Status; check = $Check; evidence = $Evidence; fix = $Fix }
}

function Get-Findings($d) {
    $days = $d.days

    if ($null -eq $d.unexpectedReboots) { New-Finding UNKNOWN 'Unexpected reboots' 'System log could not be read' }
    elseif ($d.unexpectedReboots.count -gt 0) {
        New-Finding CRITICAL 'Unexpected reboots' "$($d.unexpectedReboots.count) Kernel-Power 41 event(s) in $days days: $($d.unexpectedReboots.times -join ', ')" 'Check BugcheckCode in the event details, minidumps, PSU/power source and temperatures.'
    } else { New-Finding OK 'Unexpected reboots' "None in $days days" }

    if ($null -eq $d.hardwareErrors) { New-Finding UNKNOWN 'Hardware errors (WHEA)' 'System log could not be read' }
    elseif ($d.hardwareErrors.count -gt 0) {
        New-Finding CRITICAL 'Hardware errors (WHEA)' "$($d.hardwareErrors.count) error event(s) in $days days" 'Disable overclock/EXPO/undervolt and retest; check CPU, RAM and PCIe devices.'
    } else { New-Finding OK 'Hardware errors (WHEA)' "None in $days days" }

    if ($null -eq $d.fastStartupFailures) { New-Finding UNKNOWN 'Fast Startup' 'System log could not be read' }
    elseif ($d.fastStartupFailures.count -gt 0) {
        New-Finding WARNING 'Fast Startup' "$($d.fastStartupFailures.count) failed fast boot(s) in $days days (Kernel-Boot 29)" 'Consider disabling Fast Startup, especially on dual-boot machines.'
    } else { New-Finding OK 'Fast Startup' "No failures in $days days" }

    if ($null -eq $d.ram) {
        New-Finding UNKNOWN 'Memory channels' 'Memory modules could not be read'
        New-Finding UNKNOWN 'Memory speed' 'Memory modules could not be read'
    } else {
        $mods = @($d.ram.modules)
        if ($mods.Count -eq 1) {
            New-Finding WARNING 'Memory channels' "Only one module reported ($($mods[0].sizeGB) GB): likely single channel" 'Use a matched pair of modules in the slots recommended by the manual.'
        } else { New-Finding OK 'Memory channels' "$($mods.Count) modules reported (channel mode itself is not verified)" }

        $known = @($mods | Where-Object { $_.ratedMTs -gt 0 -and $_.configuredMTs -gt 0 })
        $slow = @($known | Where-Object { $_.configuredMTs -lt $_.ratedMTs })
        if (-not $known.Count) { New-Finding UNKNOWN 'Memory speed' 'Firmware does not report memory speed' }
        elseif ($slow.Count) {
            New-Finding WARNING 'Memory speed' "Running at $($slow[0].configuredMTs) MT/s, rated $($slow[0].ratedMTs) MT/s" 'Check XMP/EXPO in the BIOS and the CPU supported speed, then run a stability test.'
        } else { New-Finding OK 'Memory speed' "$($known[0].configuredMTs) MT/s" }
    }

    if ($null -eq $d.disks -or -not @($d.disks.items).Count) { New-Finding UNKNOWN 'Disk health' 'Physical disks could not be read' }
    else {
        foreach ($k in @($d.disks.items)) {
            if ($k.health -ne 'Healthy') {
                New-Finding CRITICAL "Disk health: $($k.name)" "Windows reports '$($k.health)'" 'Back up the data now and check SMART.'
            } else { New-Finding OK "Disk health: $($k.name)" 'Healthy' }
            if ($null -eq $k.wearPct) {
                New-Finding UNKNOWN "Disk wear: $($k.name)" 'Not available (needs Administrator, or not exposed by the drive)'
            } elseif ($k.wearPct -ge 80) {
                New-Finding WARNING "Disk wear: $($k.name)" "$($k.wearPct)% of rated endurance used" 'Plan a replacement.'
            } else { New-Finding OK "Disk wear: $($k.name)" "$($k.wearPct)% used" }
        }
    }

    if ($null -eq $d.volumes -or -not @($d.volumes.items).Count) { New-Finding UNKNOWN 'Free space' 'Volumes could not be read' }
    else {
        foreach ($v in @($d.volumes.items)) {
            $e = "$($v.freePct)% free of $($v.sizeGB) GB"
            if ($v.freePct -lt 5) { New-Finding CRITICAL "Free space $($v.letter)" $e 'Free up space: updates and performance will suffer.' }
            elseif ($v.freePct -lt 15) { New-Finding WARNING "Free space $($v.letter)" $e 'Consider freeing up space.' }
            else { New-Finding OK "Free space $($v.letter)" $e }
        }
    }

    if ($null -eq $d.devices) { New-Finding UNKNOWN 'Device drivers' 'Devices could not be read' }
    elseif (@($d.devices.problems).Count) {
        $list = (@($d.devices.problems) | ForEach-Object { "$($_.class) (code $($_.code))" }) -join ', '
        New-Finding WARNING 'Device drivers' "$(@($d.devices.problems).Count) device(s) with errors: $list" 'Open Device Manager and reinstall or update the drivers.'
    } else { New-Finding OK 'Device drivers' 'No devices reporting errors' }

    if ($null -eq $d.bios) { New-Finding UNKNOWN 'BIOS age' 'BIOS info could not be read' }
    else {
        $scanned = [datetime]::Parse($d.scannedAt, [Globalization.CultureInfo]::InvariantCulture)
        $built = [datetime]::Parse($d.bios.date, [Globalization.CultureInfo]::InvariantCulture)
        $age = [int]($scanned - $built).TotalDays
        $e = "Version $($d.bios.version), dated $($d.bios.date) ($age days old)"
        if ($age -gt 730) { New-Finding WARNING 'BIOS age' $e 'Check the vendor site for a newer BIOS.' }
        else { New-Finding OK 'BIOS age' $e }
    }
}

function ConvertTo-Report($d, $findings) {
    $icon = @{
        CRITICAL = [char]::ConvertFromUtf32(0x1F534); WARNING = [char]::ConvertFromUtf32(0x1F7E1)
        OK = [char]::ConvertFromUtf32(0x1F7E2); UNKNOWN = [char]::ConvertFromUtf32(0x26AA)
    }
    $order = @{ CRITICAL = 0; WARNING = 1; UNKNOWN = 2; OK = 3 }
    $n = @{ CRITICAL = 0; WARNING = 0; UNKNOWN = 0; OK = 0 }
    foreach ($f in $findings) { $n[$f.status]++ }

    $out = New-Object System.Collections.Generic.List[string]
    $title = if ($d.system) { "$($d.system.manufacturer) $($d.system.model)" } else { 'Unknown machine' }
    $out.Add("# Scan report: $title")
    $out.Add('')
    $out.Add("Scanned $($d.scannedAt), event window $($d.days) days.")
    $out.Add('')
    $out.Add("**$($n.CRITICAL) critical, $($n.WARNING) warnings, $($n.UNKNOWN) not checked, $($n.OK) ok**")
    $out.Add('')
    $out.Add('## Hardware')
    $out.Add('')
    if ($d.system) { $out.Add("* **OS:** $($d.system.os) ($($d.system.osVersion))") }
    if ($d.cpu) { $out.Add("* **CPU:** $($d.cpu.name) ($($d.cpu.cores) cores / $($d.cpu.threads) threads)") }
    if ($d.ram) { foreach ($m in @($d.ram.modules)) { $out.Add("* **RAM:** $($m.sizeGB) GB $($m.manufacturer) @ $($m.configuredMTs) MT/s") } }
    if ($d.gpu) {
        foreach ($g in @($d.gpu.adapters)) {
            $vram = if ($g.vramGB) { ", $($g.vramGB) GB VRAM" } else { '' }
            $out.Add("* **GPU:** $($g.name)$vram (driver $($g.driver))")
        }
    }
    if ($d.disks) { foreach ($k in @($d.disks.items)) { $out.Add("* **Disk:** $($k.name), $($k.sizeGB) GB, $($k.bus)") } }
    $out.Add('')
    $out.Add('## Findings')
    $out.Add('')
    $out.Add('| | Check | Evidence | Suggested fix |')
    $out.Add('| :-- | :-- | :-- | :-- |')
    foreach ($f in ($findings | Sort-Object { $order[$_.status] }, check)) {
        $cells = @($f.check, $f.evidence, $f.fix) | ForEach-Object { "$_" -replace '\|', '\|' }
        $out.Add("| $($icon[$f.status]) | $($cells[0]) | $($cells[1]) | $($cells[2]) |")
    }
    $out -join "`n"
}

$utf8 = New-Object System.Text.UTF8Encoding($false)

if ($FromJson) {
    $src = (Resolve-Path -LiteralPath $FromJson).Path
    $data = [IO.File]::ReadAllText($src) | ConvertFrom-Json
    if (-not $OutDir) { $OutDir = Split-Path -Parent $src }
} else {
    if ($env:OS -ne 'Windows_NT') { throw 'This script supports Windows only. On Linux use scripts/baseline-test.sh' }
    if (-not $OutDir) { $OutDir = Join-Path (Get-Location).Path ('scan-win-' + (Get-Date -Format 'yyyyMMdd-HHmmss')) }
    Write-Host 'Scanning (read-only)...'
    # Round-trip through JSON so the rules see the same shape live and with -FromJson.
    $data = Get-ScanData $Days | ConvertTo-Json -Depth 6 | ConvertFrom-Json
}

$OutDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir)
[void][IO.Directory]::CreateDirectory($OutDir)

$findings = @(Get-Findings $data)
if (-not $FromJson) {
    [IO.File]::WriteAllText((Join-Path $OutDir 'scan.json'), ($data | ConvertTo-Json -Depth 6), $utf8)
}
[IO.File]::WriteAllText((Join-Path $OutDir 'report.md'), (ConvertTo-Report $data $findings), $utf8)

Write-Host ''
$colors = @{ CRITICAL = 'Red'; WARNING = 'Yellow'; UNKNOWN = 'DarkGray'; OK = 'Green' }
foreach ($f in $findings) {
    Write-Host ('[{0,-8}] {1}: {2}' -f $f.status, $f.check, $f.evidence) -ForegroundColor $colors[$f.status]
}
Write-Host "`nReport: $(Join-Path $OutDir 'report.md')"
