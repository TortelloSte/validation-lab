<#
.SYNOPSIS
  CPU + GPU stress test for Windows. Produces samples.csv, chart.svg and report.md.

.DESCRIPTION
  Records an idle baseline, then applies load and samples clocks, utilization,
  GPU temperature and GPU power once per second. No installs needed: the CPU
  load is compiled on the fly and the GPU load uses the CUDA driver that ships
  with the NVIDIA driver.

  CPU temperature is not measured (Windows exposes no reliable API for it
  without a kernel driver). GPU load and telemetry require an NVIDIA GPU.

  WARNING: this deliberately loads the machine for a long time. Save your work
  first. Press Ctrl+C to stop.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\scripts\stress.ps1
  15 minutes, CPU and GPU together.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\scripts\stress.ps1 -Minutes 3 -Target Gpu

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\scripts\stress.ps1 -FromCsv .\stress-win-...\samples.csv
  Rebuild chart and report from saved samples, without applying any load.
#>
[CmdletBinding()]
param(
    [ValidateRange(0.25, 720)][double]$Minutes = 15,
    [ValidateSet('Both', 'Cpu', 'Gpu')][string]$Target = 'Both',
    [ValidateRange(0, 600)][int]$IdleSeconds = 20,
    [ValidateRange(50, 105)][int]$MaxGpuTemp = 90,
    [string]$OutDir,
    [string]$FromCsv
)

$ErrorActionPreference = 'Stop'
$inv = [Globalization.CultureInfo]::InvariantCulture
$utf8 = New-Object System.Text.UTF8Encoding($false)
$columns = 't', 'phase', 'cpu_load', 'cpu_mhz', 'gpu_load', 'gpu_mhz', 'gpu_temp', 'gpu_watt', 'gpu_thermal'

$loadSource = @'
using System;
using System.Runtime.InteropServices;
using System.Threading;

public static class LabLoad {
    static volatile bool stop;
    public static volatile string GpuError;
    static Thread gpuThread;

    public static void StartCpu(int threads) {
        stop = false;
        for (int i = 0; i < threads; i++) {
            var t = new Thread(Spin);
            t.IsBackground = true;
            t.Priority = ThreadPriority.BelowNormal;   // keep the sampler responsive
            t.Start();
        }
    }
    static void Spin() {
        double a = 1.1, b = 1.2, c = 1.3, d = 1.4;
        while (!stop) {
            for (int i = 0; i < 200000; i++) {
                a = a * 0.9999999 + 1e-7; b = b * 0.9999998 + 2e-7;
                c = c * 0.9999997 + 3e-7; d = d * 0.9999996 + 4e-7;
            }
        }
        GC.KeepAlive(a + b + c + d);
    }

    [DllImport("nvcuda")] static extern int cuInit(uint f);
    [DllImport("nvcuda")] static extern int cuDeviceGet(out int d, int i);
    [DllImport("nvcuda")] static extern int cuDevicePrimaryCtxRetain(out IntPtr c, int d);
    [DllImport("nvcuda")] static extern int cuCtxSetCurrent(IntPtr c);
    [DllImport("nvcuda")] static extern int cuModuleLoadData(out IntPtr m, byte[] img);
    [DllImport("nvcuda")] static extern int cuModuleGetFunction(out IntPtr f, IntPtr m, string n);
    [DllImport("nvcuda", EntryPoint = "cuMemAlloc_v2")] static extern int cuMemAlloc(out ulong p, UIntPtr n);
    [DllImport("nvcuda")] static extern int cuLaunchKernel(IntPtr f, uint gx, uint gy, uint gz, uint bx, uint by, uint bz, uint sh, IntPtr s, IntPtr[] args, IntPtr extra);
    [DllImport("nvcuda")] static extern int cuCtxSynchronize();

    static void Check(int r, string what) {
        if (r != 0) throw new Exception(what + " failed (CUDA error " + r + ")");
    }
    public static void StartGpu(string ptx) {
        stop = false; GpuError = null;
        gpuThread = new Thread(() => {
            try {
                int dev; IntPtr ctx, mod, fn; ulong buf;
                Check(cuInit(0), "cuInit");
                Check(cuDeviceGet(out dev, 0), "cuDeviceGet");
                Check(cuDevicePrimaryCtxRetain(out ctx, dev), "cuDevicePrimaryCtxRetain");
                Check(cuCtxSetCurrent(ctx), "cuCtxSetCurrent");
                Check(cuModuleLoadData(out mod, System.Text.Encoding.ASCII.GetBytes(ptx + "\0")), "cuModuleLoadData");
                Check(cuModuleGetFunction(out fn, mod, "burn"), "cuModuleGetFunction");
                Check(cuMemAlloc(out buf, (UIntPtr)(4096u * 256 * 4)), "cuMemAlloc");
                IntPtr a0 = Marshal.AllocHGlobal(8), a1 = Marshal.AllocHGlobal(4);
                Marshal.WriteInt64(a0, (long)buf);
                // Short launches, so Windows' 2-second GPU watchdog (TDR) is never hit.
                Marshal.WriteInt32(a1, 20000);
                while (!stop) {
                    Check(cuLaunchKernel(fn, 4096, 1, 1, 256, 1, 1, 0, IntPtr.Zero, new[] { a0, a1 }, IntPtr.Zero), "cuLaunchKernel");
                    Check(cuCtxSynchronize(), "cuCtxSynchronize");
                }
            } catch (Exception e) { GpuError = e.Message; }
        });
        gpuThread.IsBackground = true;
        gpuThread.Start();
    }
    public static void Stop() {
        stop = true;
        if (gpuThread != null) gpuThread.Join(5000);
    }
}
'@

$ptx = @'
.version 6.4
.target sm_50
.address_size 64
.visible .entry burn(.param .u64 out, .param .u32 iters)
{
  .reg .pred %p;
  .reg .u32 %i, %n, %t, %b, %d;
  .reg .u64 %a, %o;
  .reg .f32 %x<4>;
  ld.param.u64 %a, [out];
  ld.param.u32 %n, [iters];
  mov.u32 %t, %tid.x;
  mov.u32 %b, %ctaid.x;
  mov.u32 %d, %ntid.x;
  mad.lo.u32 %t, %b, %d, %t;
  cvt.rn.f32.u32 %x0, %t;
  add.f32 %x1, %x0, 1.0;
  add.f32 %x2, %x0, 2.0;
  add.f32 %x3, %x0, 3.0;
  mov.u32 %i, 0;
LOOP:
  fma.rn.f32 %x0, %x0, 0f3F7FFFF0, 0f3A83126F;
  fma.rn.f32 %x1, %x1, 0f3F7FFFF0, 0f3A83126F;
  fma.rn.f32 %x2, %x2, 0f3F7FFFF0, 0f3A83126F;
  fma.rn.f32 %x3, %x3, 0f3F7FFFF0, 0f3A83126F;
  add.u32 %i, %i, 1;
  setp.lt.u32 %p, %i, %n;
  @%p bra LOOP;
  add.f32 %x0, %x0, %x1;
  add.f32 %x2, %x2, %x3;
  add.f32 %x0, %x0, %x2;
  mul.wide.u32 %o, %t, 4;
  add.u64 %a, %a, %o;
  st.global.f32 [%a], %x0;
  ret;
}
'@

function Get-Sample([double]$T, [string]$Phase, $Smi, [int]$BaseMhz) {
    $s = [ordered]@{}; foreach ($c in $columns) { $s[$c] = '' }
    $s.t = [math]::Round($T, 1).ToString($inv); $s.phase = $Phase
    try {
        $p = Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation -Filter "Name='_Total'"
        $s.cpu_load = "$([math]::Min(100, [int]$p.PercentProcessorTime))"
        if ($BaseMhz -gt 0 -and $p.PercentProcessorPerformance -gt 0) {
            $s.cpu_mhz = "$([int]($BaseMhz * $p.PercentProcessorPerformance / 100))"
        }
    } catch { }
    if ($Smi) {
        $q = 'utilization.gpu,clocks.sm,temperature.gpu,power.draw,clocks_event_reasons.hw_thermal_slowdown,clocks_event_reasons.sw_thermal_slowdown'
        $line = & $Smi --id=0 "--query-gpu=$q" '--format=csv,noheader,nounits' 2>$null
        $line = @($line)[0]
        $v = "$line" -split ',\s*'
        if ($LASTEXITCODE -eq 0 -and $v.Count -eq 6) {
            $keys = 'gpu_load', 'gpu_mhz', 'gpu_temp', 'gpu_watt'
            for ($i = 0; $i -lt 4; $i++) {
                $num = 0.0
                if ([double]::TryParse($v[$i], 'Float', $inv, [ref]$num)) { $s[$keys[$i]] = $num.ToString($inv) }
            }
            if ($v[4] -eq 'Active' -or $v[5] -eq 'Active') { $s.gpu_thermal = '1' }
            elseif ($v[4] -eq 'Not Active' -and $v[5] -eq 'Not Active') { $s.gpu_thermal = '0' }
        }
    }
    [pscustomobject]$s
}

function Get-Numbers($Rows, [string]$Column) {
    @($Rows | Where-Object { "$($_.$Column)" -ne '' } | ForEach-Object { [double]::Parse($_.$Column, $inv) })
}
function Get-Median([double[]]$Values) {
    $x = @($Values | Sort-Object)
    if (-not $x.Count) { return $null }
    $x[[int][math]::Floor($x.Count / 2)]
}
function New-Finding([string]$Status, [string]$Check, [string]$Evidence, [string]$Fix = '') {
    [pscustomobject]@{ status = $Status; check = $Check; evidence = $Evidence; fix = $Fix }
}

function Get-Findings($Rows, $Meta) {
    $load = @($Rows | Where-Object { $_.phase -eq 'load' })
    $secs = if ($load.Count -gt 1) { (Get-Numbers $load t)[-1] - (Get-Numbers $load t)[0] } else { 0 }

    if (-not $Meta.completed) {
        New-Finding CRITICAL 'Test completion' "Test did not finish: $($Meta.stopReason)" 'If the machine froze or rebooted, check cooling, PSU and any overclock/EXPO profile.'
    } else { New-Finding OK 'Test completion' "Finished, $([int]$secs) s under load" }

    foreach ($part in 'cpu', 'gpu') {
        $label = $part.ToUpper()
        if ($Meta.target -ne 'Both' -and $Meta.target -ne $part) { continue }
        $util = Get-Numbers $load "${part}_load"
        $mhz = Get-Numbers $load "${part}_mhz"
        if ($part -eq 'gpu' -and $Meta.gpuError) {
            New-Finding UNKNOWN 'GPU load' "Load could not run: $($Meta.gpuError)"; continue
        }
        if (-not $util.Count) { New-Finding UNKNOWN "$label load" 'No utilization samples'; continue }
        $med = Get-Median $util
        if ($med -lt 85) {
            New-Finding UNKNOWN "$label load" "Median utilization only $([int]$med)%: the machine was not really stressed"; continue
        }
        New-Finding OK "$label load" "Median utilization $([int]$med)%"

        if ($secs -lt 120 -or $mhz.Count -lt 30) {
            New-Finding UNKNOWN "$label sustained clock" 'Not enough data to judge (needs at least 2 minutes under load)'
        } else {
            $n = [int][math]::Floor($mhz.Count / 5)
            $first = Get-Median $mhz[0..($n - 1)]
            $last = Get-Median $mhz[($mhz.Count - $n)..($mhz.Count - 1)]
            $drop = [math]::Round(100 * ($first - $last) / $first, 1)
            $e = "$([int]$first) MHz at the start, $([int]$last) MHz at the end"
            if ($drop -gt 10) { New-Finding WARNING "$label sustained clock" "$e (-$($drop.ToString($inv))%)" 'Check cooling, airflow and power limits.' }
            else { New-Finding OK "$label sustained clock" $e }
        }
    }

    if ($Meta.target -ne 'Cpu') {
        $temp = Get-Numbers $load gpu_temp
        if (-not $temp.Count) { New-Finding UNKNOWN 'GPU temperature' 'No temperature samples' }
        else {
            $max = ($temp | Measure-Object -Maximum).Maximum
            $e = "Peak $([int]$max) C"
            if ($max -ge 85) { New-Finding WARNING 'GPU temperature' $e 'Check case airflow, fan curve and dust.' }
            else { New-Finding OK 'GPU temperature' $e }
        }
        $flags = Get-Numbers $load gpu_thermal
        if (-not $flags.Count) { New-Finding UNKNOWN 'GPU thermal throttling' 'Driver did not report throttle reasons' }
        else {
            $hot = @($flags | Where-Object { $_ -eq 1 }).Count
            if ($hot) { New-Finding CRITICAL 'GPU thermal throttling' "Driver reported thermal slowdown in $hot of $($flags.Count) samples" 'Improve GPU cooling before trusting any performance number.' }
            else { New-Finding OK 'GPU thermal throttling' "No thermal slowdown in $($flags.Count) samples" }
        }
    }
    New-Finding UNKNOWN 'CPU temperature' 'Not measured by this script (check with HWiNFO or similar)'
}

function ConvertTo-Svg($Rows) {
    $panels = @(
        @{ col = 'cpu_load'; title = 'CPU load (%)'; color = '#2563eb' }
        @{ col = 'cpu_mhz'; title = 'CPU clock (MHz)'; color = '#2563eb' }
        @{ col = 'gpu_load'; title = 'GPU load (%)'; color = '#16a34a' }
        @{ col = 'gpu_mhz'; title = 'GPU clock (MHz)'; color = '#16a34a' }
        @{ col = 'gpu_temp'; title = 'GPU temperature (C)'; color = '#dc2626' }
        @{ col = 'gpu_watt'; title = 'GPU power (W)'; color = '#d97706' }
    )
    $w = 900; $h = 130; $left = 60; $plotW = 810; $plotH = 82
    $all = Get-Numbers $Rows t
    $tMax = if ($all.Count) { [math]::Max(1, ($all | Measure-Object -Maximum).Maximum) } else { 1 }
    $svg = New-Object System.Text.StringBuilder
    [void]$svg.Append("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 $w $($h * $panels.Count + 25)' font-family='sans-serif'><rect width='100%' height='100%' fill='white'/>")
    $loadStart = @($Rows | Where-Object { $_.phase -eq 'load' } | Select-Object -First 1)
    $k = 0
    foreach ($p in $panels) {
        $top = $k * $h + 30
        [void]$svg.Append("<text x='$left' y='$($top - 9)' font-size='13' font-weight='600' fill='#111'>$($p.title)</text>")
        [void]$svg.Append("<rect x='$left' y='$top' width='$plotW' height='$plotH' fill='#f8fafc' stroke='#e2e8f0'/>")
        if ($loadStart.Count) {
            $x = ($left + $plotW * [double]::Parse($loadStart[0].t, $inv) / $tMax).ToString('0.0', $inv)
            [void]$svg.Append("<line x1='$x' x2='$x' y1='$top' y2='$($top + $plotH)' stroke='#94a3b8' stroke-dasharray='4 3'/>")
        }
        $valid = @($Rows | Where-Object { "$($_.($p.col))" -ne '' })
        if (-not $valid.Count) {
            [void]$svg.Append("<text x='$($left + $plotW / 2)' y='$($top + 46)' font-size='12' fill='#94a3b8' text-anchor='middle'>no data</text>")
        } else {
            $max = ((Get-Numbers $valid $p.col) | Measure-Object -Maximum).Maximum
            $yMax = if ($p.col -like '*_load') { 100 } else { [math]::Max(1, [math]::Ceiling($max * 1.1)) }
            $pts = foreach ($r in $valid) {
                $x = $left + $plotW * [double]::Parse($r.t, $inv) / $tMax
                $y = $top + $plotH - $plotH * [double]::Parse($r.($p.col), $inv) / $yMax
                $x.ToString('0.0', $inv) + ',' + $y.ToString('0.0', $inv)
            }
            [void]$svg.Append("<polyline fill='none' stroke='$($p.color)' stroke-width='1.6' stroke-linejoin='round' points='$($pts -join ' ')'/>")
            [void]$svg.Append("<text x='$($left - 6)' y='$($top + 10)' font-size='11' fill='#64748b' text-anchor='end'>$yMax</text>")
            [void]$svg.Append("<text x='$($left - 6)' y='$($top + $plotH)' font-size='11' fill='#64748b' text-anchor='end'>0</text>")
        }
        $k++
    }
    $foot = $h * $panels.Count + 12
    [void]$svg.Append("<text x='$left' y='$foot' font-size='11' fill='#64748b'>0 s</text><text x='$($left + $plotW)' y='$foot' font-size='11' fill='#64748b' text-anchor='end'>$([int]$tMax) s</text>")
    [void]$svg.Append("<text x='$($left + $plotW / 2)' y='$foot' font-size='11' fill='#64748b' text-anchor='middle'>dashed line = load starts</text></svg>")
    $svg.ToString()
}

function Write-Results($Rows, $Meta, [string]$Dir) {
    $findings = @(Get-Findings $Rows $Meta)
    $icon = @{
        CRITICAL = [char]::ConvertFromUtf32(0x1F534); WARNING = [char]::ConvertFromUtf32(0x1F7E1)
        OK = [char]::ConvertFromUtf32(0x1F7E2); UNKNOWN = [char]::ConvertFromUtf32(0x26AA)
    }
    $md = @(
        '# Stress test report', '',
        "Started $($Meta.startedAt), target: $($Meta.target), planned load: $($Meta.minutes.ToString($inv)) min.", '',
        '| | Check | Evidence | Suggested fix |', '| :-- | :-- | :-- | :-- |'
    )
    foreach ($f in $findings) {
        $cells = @($f.check, $f.evidence, $f.fix) | ForEach-Object { "$_" -replace '\|', '\|' }
        $md += "| $($icon[$f.status]) | $($cells[0]) | $($cells[1]) | $($cells[2]) |"
    }
    $md += '', '![Stress test chart](chart.svg)'
    [IO.File]::WriteAllText((Join-Path $Dir 'report.md'), ($md -join "`n"), $utf8)
    [IO.File]::WriteAllText((Join-Path $Dir 'chart.svg'), (ConvertTo-Svg $Rows), $utf8)
    Write-Host ''
    $colors = @{ CRITICAL = 'Red'; WARNING = 'Yellow'; UNKNOWN = 'DarkGray'; OK = 'Green' }
    foreach ($f in $findings) {
        Write-Host ('[{0,-8}] {1}: {2}' -f $f.status, $f.check, $f.evidence) -ForegroundColor $colors[$f.status]
    }
    Write-Host "`nReport: $(Join-Path $Dir 'report.md')"
}

if ($FromCsv) {
    $csv = (Resolve-Path -LiteralPath $FromCsv).Path
    $src = Split-Path -Parent $csv
    $meta = [IO.File]::ReadAllText((Join-Path $src 'stress.json')) | ConvertFrom-Json
    if (-not $OutDir) { $OutDir = $src }
    $OutDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir)
    [void][IO.Directory]::CreateDirectory($OutDir)
    Write-Results @(Import-Csv -LiteralPath $csv) $meta $OutDir
    return
}

if ($env:OS -ne 'Windows_NT') { throw 'This script supports Windows only.' }
if (-not $OutDir) { $OutDir = Join-Path (Get-Location).Path ('stress-win-' + (Get-Date -Format 'yyyyMMdd-HHmmss')) }
$OutDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir)
[void][IO.Directory]::CreateDirectory($OutDir)

Add-Type -TypeDefinition $loadSource
$smi = (Get-Command nvidia-smi -ErrorAction SilentlyContinue | Select-Object -First 1).Source
$baseMhz = 0
try { $baseMhz = [int]@(Get-CimInstance Win32_Processor)[0].MaxClockSpeed } catch { }

$meta = [ordered]@{
    startedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'); target = $Target; minutes = $Minutes
    completed = $false; stopReason = 'interrupted (Ctrl+C, crash, freeze or power loss)'; gpuError = $null
}
function Save-Meta { [IO.File]::WriteAllText((Join-Path $OutDir 'stress.json'), ($meta | ConvertTo-Json), $utf8) }
# Written before any load starts: if the machine dies mid-test, this says so.
Save-Meta

$csvPath = Join-Path $OutDir 'samples.csv'
$writer = New-Object IO.StreamWriter($csvPath, $false, $utf8)
$writer.AutoFlush = $true
$writer.WriteLine($columns -join ',')

$clock = [Diagnostics.Stopwatch]::StartNew()
$loading = $false
$gpuBlind = 0
$gpuSkip = $null
$end = $IdleSeconds + $Minutes * 60
Write-Host "Idle baseline for $IdleSeconds s, then $Minutes min of load ($Target). Ctrl+C to stop."
try {
    while ($clock.Elapsed.TotalSeconds -lt $end) {
        $t = $clock.Elapsed.TotalSeconds
        if (-not $loading -and $t -ge $IdleSeconds) {
            Write-Host 'Load ON'
            if ($Target -ne 'Gpu') { [LabLoad]::StartCpu([Environment]::ProcessorCount) }
            if ($Target -ne 'Cpu') {
                # Never load a GPU whose temperature we cannot read: the safety stop would be blind.
                if ((Get-Sample $t 'probe' $smi $baseMhz).gpu_temp -ne '') { [LabLoad]::StartGpu($ptx) }
                else { $gpuSkip = 'GPU temperature is not readable (no nvidia-smi?), so GPU load was not started' }
            }
            $loading = $true
        }
        $s = Get-Sample $t $(if ($loading) { 'load' } else { 'idle' }) $smi $baseMhz
        $writer.WriteLine(($columns | ForEach-Object { $s.$_ }) -join ',')
        Write-Host ('{0,5}s  {1,-4}  CPU {2,3}% {3,4} MHz   GPU {4,3}% {5,4} MHz {6,3} C {7,6} W' -f [int]$t, $s.phase, $s.cpu_load, $s.cpu_mhz, $s.gpu_load, $s.gpu_mhz, $s.gpu_temp, $s.gpu_watt)
        if ($s.gpu_temp -ne '' -and [double]::Parse($s.gpu_temp, $inv) -ge $MaxGpuTemp) {
            $meta.stopReason = "safety stop: GPU reached $($s.gpu_temp) C (limit $MaxGpuTemp C)"
            break
        }
        if ($loading -and $Target -ne 'Cpu' -and -not $gpuSkip) {
            $gpuBlind = if ($s.gpu_temp -eq '') { $gpuBlind + 1 } else { 0 }
            if ($gpuBlind -ge 5) {
                $meta.stopReason = 'safety stop: GPU temperature became unreadable during the test'
                break
            }
        }
        $wait = 1000 - [int](($clock.Elapsed.TotalSeconds - $t) * 1000)
        if ($wait -gt 0) { Start-Sleep -Milliseconds $wait }
    }
    if ($clock.Elapsed.TotalSeconds -ge $end) { $meta.completed = $true; $meta.stopReason = '' }
} finally {
    [LabLoad]::Stop()
    $meta.gpuError = if ($gpuSkip) { $gpuSkip } else { [LabLoad]::GpuError }
    $writer.Dispose()
    Save-Meta
    Write-Host 'Load OFF'
}

Write-Results @(Import-Csv -LiteralPath $csvPath) ($meta | ConvertTo-Json | ConvertFrom-Json) $OutDir
