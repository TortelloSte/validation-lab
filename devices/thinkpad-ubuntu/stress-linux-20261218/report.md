# Stress test: 21MDS24700 (ThinkPad T14 Gen 5)

* **Date:** 2026-12-18
* **CPU:** AMD Ryzen 7 PRO 8840U w/ Radeon 780M Graphics (16 threads)
* **Kernel:** 7.0.0-44-generic
* **Governor / platform profile:** powersave / balanced
* **On AC power:** yes
* **Test:** 30s idle, 5 min load on all threads (`yes`), 60s cooldown, 1 Hz sampling
* **Limitations:** no wall-power meter, so power is the package power reported by the kernel (not wall draw); ambient temperature not recorded; synthetic integer load, not a vendor-grade benchmark

## Results
| Phase | CPU temp min/avg/max (C) | Avg clock min/avg/max (MHz) | Package power min/avg/max (W) | Fan min/avg/max (RPM) |
| :--- | :--- | :--- | :--- | :--- |
| Idle | 46 / 47 / 48 | - | - | - |
| Load | 46 / 76 / 86 | 3027 / 3406 / 3868 | 7 / 25 / 32 | 1936 / 3484 / 3722 |
| Cooldown | 45 / 51 / 75 | - | - | - |

## Findings
* Moderate clock drop of 11% during the run (3818 to 3373 MHz). Likely normal boost decay, worth comparing with other machines.

Raw data: `samples.csv`.
