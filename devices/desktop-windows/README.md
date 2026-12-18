# ASRock B850 Steel Legend WiFi (Desktop - Windows)

## Specs & Hardware Summary
* **CPU:** AMD Ryzen 5 7500F (6-Core / 12-Thread)
* **RAM:** 16 GB Kingston DDR5 (Speed: 5600 MT/s, Configured: 5200 MT/s)
* **Storage:** 2x WD_BLACK SN7100 1TB (NVMe), 1x Corsair MP600 ELITE 1TB (NVMe), 1x SanDisk Extreme 55AE (USB SSD)
* **Networking:** ASRock B850 Steel Legend WiFi integrated (Wi-Fi / LAN)
* **GPU / Accelerator:** NVIDIA GeForce RTX 5060 Ti (Driver: 32.0.16.2124)
* **BIOS / Firmware Version:** AMI 4.43 (2026-06-24) on ASRock B850 Steel Legend WiFi

## Test Environment
* **OS & Kernel:** Windows NT 10.0.26300.0
* **Power Profile / TDP:** Bilanciato (Windows active power scheme)
* **Ambient Temp:** Not yet logged
* **Notes on Setup:** Dual-boot desktop (Windows configuration); baseline snapshot captured via PowerShell. RAM currently running at 5200 MT/s vs 5600 MT/s rated.

## Power & Thermals
| State / Workload | Wall Power (W) | CPU Temp (°C) | Notes / Throttling |
| :--- | :--- | :--- | :--- |
| Idle | | | |
| Light / Mixed Load | | | |
| Sustained CPU Load | | | |
| Sustained GPU / AI Load | | | |

## Linux Compatibility & Quirks
* **Boot / UEFI / ACPI:**
* **NIC / Wi-Fi / Bluetooth:**
* **iGPU / Display / Media:**
* **Sleep / Suspend / Wake:**
* **Fan Curve & Noise:**

## Issues Found & Fixes
### Issue 1: RAM running below rated speed (5200 vs 5600 MT/s)
* **Symptom:** Kingston memory reports 5600 speed but ConfiguredClockSpeed is 5200.
* **Cause / Logs (dmesg, journalctl, etc.):** EXPO/XMP profile likely not enabled or memory controller trained at 5200 MT/s.
* **Fix / Workaround:** Check EXPO/XMP settings in BIOS 4.43 and verify stability.

## Real-World Workload Notes
*(Proxmox, K3s, Docker, local LLM inference, NAS, edge workload, etc.)*


## Diagnostic Notes (7-Day System Log)
* **Power Scheme:** Bilanciato (381b4222-f694-41f0-9685-ff5bb260df2e).
* **Service Timeout:** Steam Client Service hit a 90s startup timeout (Event ID 7000 / 7009).
* **Other System Errors:** Windows Firewall config read error (Event ID 2042, access denied) and service error on *"Administration af downloadede kort"* (Event ID 7023, unsupported request) — worth checking if tied to language/certificate/smartcard components.
