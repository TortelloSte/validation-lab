# Lenovo ThinkPad T14 Gen 5 (21MDS24700)

Stress test: `stress-linux-20261218/` (`scripts/stress.sh -m 5`, on AC power).

Baseline snapshot: `baseline-linux-20261218/` (generated with `sudo scripts/baseline-test.sh`).

## Specs & Hardware Summary
* **CPU:** AMD Ryzen 7 PRO 8840U w/ Radeon 780M, 8 cores / 16 threads, max boost 5.13 GHz, nominal 3.30 GHz
* **RAM:** 2x 16 GB DDR5 SODIMM Ramaxel RMSB3410MD88IBF-5600, dual channel, running at 5600 MT/s (as rated), 1.1 V. 30 GiB usable, 8 GiB swap
* **Storage:** KIOXIA KBG6AZNV512G 512 GB NVMe (DRAM-less), LUKS + LVM, ext4 root
* **Networking:** Qualcomm QCNFA765 Wi-Fi (WCN785x class)
* **GPU / Accelerator:** AMD Radeon 780M (HawkPoint1, integrated)
* **BIOS / Firmware Version:** R2LET43W (1.24), 2026-09-20

## Test Environment
* **OS & Kernel:** Ubuntu 26.04.1 LTS, Linux 7.0.0-44-generic x86_64
* **Power Profile / TDP:** cpufreq driver `amd-pstate-epp`, governor `powersave`, EPP `balance_power`, boost enabled. TDP not measured yet
* **Ambient Temp:** not recorded
* **Notes on Setup:** static snapshot with sudo; `lsmem` and `nvidia-smi` skipped (not installed / no NVIDIA GPU). The stress test used a synthetic `yes` load on all threads, not a vendor benchmark

## Power & Thermals
| State / Workload | Wall Power (W) | CPU Temp (°C) | Notes / Throttling |
| :--- | :--- | :--- | :--- |
| Idle (30 s, AC, balanced) | not measured | 46-48 | Single earlier sample during normal use: 60-61 C, fans ~1990 RPM |
| Light / Mixed Load | | | not measured |
| Sustained CPU Load (5 min, 16 threads) | not measured (package power avg 25 W, peak 32 W) | avg 76, peak 86 | Avg clock 3.4 GHz (3.8 at start, 3.4 at end, -11%), fans 1940-3720 RPM. Ramps to 84 C in about 30 s then settles at ~75 C. No hard throttling |
| Sustained GPU / AI Load | | | not measured |

## Linux Compatibility & Quirks
* **Boot / UEFI / ACPI:** no ACPI or firmware errors in `dmesg --level=err,warn`
* **NIC / Wi-Fi / Bluetooth:** Wi-Fi works (`ath11k_pci`), but see Issue 1; Bluetooth not checked
* **iGPU / Display / Media:** Radeon 780M detected
* **Sleep / Suspend / Wake:** not tested
* **Fan Curve & Noise:** fans rise from ~2000 to ~3700 RPM under full CPU load; noise not measured

## Issues Found & Fixes
### Issue 1: Audit log flood and ath11k warning in dmesg
* **Symptom:** about 110 of the 114 `dmesg` warn/err lines are `kauditd_printk_skb: ~225 callbacks suppressed`, repeated every 5 s. Also two `ath11k_pci 0000:02:00.0: msdu_done bit in attention is not set` lines.
* **Cause / Logs:** not investigated. The flood means something generates a very large number of kernel audit events (often AppArmor denials). The ath11k line is a known harmless-looking Wi-Fi driver warning, not confirmed here.
* **Fix / Workaround:** none yet. Next step: `sudo journalctl -k | grep -i audit` and `sudo aa-status` to find the source.

## Real-World Workload Notes
-
