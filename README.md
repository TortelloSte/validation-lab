# Validation Lab

Hardware validation notes, Linux/BIOS fixes, and real-world test results for mini PCs and compact servers.

The goal is simple: take compact hardware, run reproducible baseline tests, document real issues (thermals, power limits, kernel/driver quirks), and share working fixes and configurations.

## Repository Structure

* `devices/` — One folder per device, containing test logs, notes, fixes, and configs.
* `templates/` — Standardized report template used for each device.
* `scripts/` — Baseline scripts for collecting system info and running repeatable tests.

## Quick start

`scan.ps1` and `baseline-test.sh` are read-only. `stress.ps1` puts the machine under heavy load but changes no settings.

**Windows** (PowerShell 5.1+) - scans the machine and writes `scan.json` plus a `report.md` with findings and suggested fixes:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\scan.ps1
```

Run it as Administrator to also try reading SSD wear. Use `-Days 30` for a longer event-log window.

**Windows stress test** - 15 minutes of CPU + GPU load, sampled every second. Writes `samples.csv`, `chart.svg` and a `report.md` with findings. No installs needed:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\stress.ps1
```

Save your work first. Use `-Minutes 5` for a shorter run or `-Target Cpu` / `-Target Gpu` for one component. GPU load needs an NVIDIA GPU and stops automatically at 90 C (`-MaxGpuTemp`). CPU temperature is not measured.

**Linux** - collects a raw baseline as text files (no automated findings yet):

```bash
bash scripts/baseline-test.sh
```

Run it with `sudo` to include `dmidecode` and `dmesg`. Missing tools are skipped.

Review the output before publishing it, even though the scripts avoid or redact serials, MAC/IP addresses and hostnames.

## Contact

* **Email:** stefano.alberti.perdicchia@outlook.com
