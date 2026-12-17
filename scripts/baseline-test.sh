#!/usr/bin/env bash
set -euo pipefail

# Output directory (default: ./baseline-YYYYMMDD-HHMMSS)
OUT_DIR="\"
mkdir -p "\"

echo "Collecting baseline system info into \ ..."

run_cmd() {
  local name="\"
  shift
  if command -v "\" >/dev/null 2>&1; then
    echo "-> \"
    "\$@" > "\/\.txt" 2>&1 || true
  else
    echo "-> skipping \ (command '\' not found)"
  fi
}

# OS & Kernel
run_cmd "uname" uname -a
[ -f /etc/os-release ] && cp /etc/os-release "\/os-release.txt"
run_cmd "cmdline" cat /proc/cmdline

# Hardware & Firmware
run_cmd "lscpu" lscpu
run_cmd "lsmem" lsmem
run_cmd "lsblk" lsblk -o NAME,SIZE,TYPE,FSTYPE,MODEL,SERIAL,MOUNTPOINTS
run_cmd "lspci" lspci -nnk
run_cmd "lsusb" lsusb
run_cmd "dmidecode" sudo -n dmidecode -t bios -t system -t baseboard -t memory
run_cmd "sensors" sensors

# Networking
run_cmd "ip-addr" ip -br addr
run_cmd "ip-link" ip -br link

# Kernel logs (errors & warnings only)
run_cmd "dmesg-errors" sudo -n dmesg --level=err,warn

# Power & Frequency scaling (if available)
run_cmd "cpupower" cpupower frequency-info

echo "Done. Saved baseline snapshot to: \"
