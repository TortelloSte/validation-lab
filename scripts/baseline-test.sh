#!/usr/bin/env bash
# Read-only hardware/system baseline for Linux.
#
# Usage: ./scripts/baseline-test.sh [output-dir]
#   Default output dir: ./baseline-linux-YYYYMMDD-HHMMSS
#   Run with sudo to also collect dmidecode and dmesg.
#
# Serials, UUIDs, MAC/IP addresses and the hostname are not collected or are
# redacted. Always review the output before publishing it.
set -euo pipefail

if [[ "$(uname -s)" != "Linux" ]]; then
  echo "This script supports Linux only. On Windows use scripts/scan.ps1" >&2
  exit 1
fi

OUT_DIR="${1:-./baseline-linux-$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$OUT_DIR"

SUDO=()
if [[ $EUID -ne 0 ]] && command -v sudo >/dev/null 2>&1; then
  SUDO=(sudo -n)
fi

HOST="$(cat /proc/sys/kernel/hostname 2>/dev/null || true)"

redact() {
  local args=(
    -e 's/([[:xdigit:]]{2}:){5}[[:xdigit:]]{2}/<mac>/g'
    -e 's/[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}/<uuid>/g'
    -e 's/(^|[^0-9.])([0-9]{1,3}\.){3}[0-9]{1,3}($|[^0-9.])/\1<ipv4>\3/g'
    -e 's/([[:xdigit:]]{1,4}:){7}[[:xdigit:]]{1,4}/<ipv6>/g'
    -e 's/([[:xdigit:]]{1,4}:)+:([[:xdigit:]]{1,4}(:[[:xdigit:]]{1,4})*)?/<ipv6>/g'
    -e 's/((Serial ?Number|SerialNumber|Asset Tag|iSerial)[: ]).*/\1 <redacted>/I'
  )
  # Only redact hostnames that are safe to use as a sed pattern.
  if [[ "$HOST" =~ ^[A-Za-z0-9._-]{3,}$ && "$HOST" != "localhost" ]]; then
    args+=(-e "s/${HOST//./\\.}/<hostname>/g")
  fi
  sed -E "${args[@]}"
}

# run <name> <command...> : save redacted output to $OUT_DIR/<name>.txt
ok=0 skipped=0 failed=0
run() {
  local name="$1"; shift
  local bin="$1"
  [[ "$bin" == "sudo" ]] && bin="$3"
  if ! command -v "$bin" >/dev/null 2>&1; then
    echo "  [skip] $name ($bin not installed)"
    skipped=$((skipped + 1))
    return 0
  fi
  local filter=redact
  # Version strings (e.g. 6.6.87.2) look like IPv4 addresses; these hold no private data.
  [[ "$name" == "uname" || "$name" == "os-release" ]] && filter=cat
  if "$@" 2>&1 | "$filter" > "$OUT_DIR/$name.txt"; then
    echo "  [ ok ] $name"
    ok=$((ok + 1))
  else
    echo "  [fail] $name (see $OUT_DIR/$name.txt)"
    failed=$((failed + 1))
  fi
}

echo "Collecting baseline into $OUT_DIR"

run uname      uname -srmo
[[ -r /etc/os-release ]] && run os-release cat /etc/os-release
run lscpu      lscpu
run memory     cat /proc/meminfo
run lsmem      lsmem
run lsblk      lsblk -o NAME,SIZE,TYPE,FSTYPE,MODEL
run disk-usage df -hT -x tmpfs -x devtmpfs
run lspci      lspci -nnk
run lsusb      lsusb
run sensors    sensors
run cpupower   cpupower frequency-info
run nvidia     nvidia-smi --query-gpu=name,driver_version,memory.total,temperature.gpu,power.draw --format=csv
run dmidecode  ${SUDO[@]+"${SUDO[@]}"} dmidecode -t bios -t baseboard -t memory
run dmesg-errors ${SUDO[@]+"${SUDO[@]}"} dmesg --level=err,warn

echo "Done: $ok ok, $skipped skipped, $failed failed."
echo "Review the files before committing them."
