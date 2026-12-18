#!/usr/bin/env bash
# CPU stress test for Linux with 1 Hz sampling of temperature, clock, power and fan.
#
# Usage: ./scripts/stress.sh [-m minutes] [-t max_cpu_temp_C] [output-dir]
#   Defaults: 5 minutes, abort at 100 C, ./stress-linux-YYYYMMDD-HHMMSS
#
# Phases: 30 s idle, <minutes> of load on all cores, 60 s cooldown.
# Writes samples.csv and report.md. Needs no root and no extra packages
# (uses `yes` as the load generator). It changes no system settings.
# Save your work first: the machine will run at full load.
set -euo pipefail

MINUTES=5
MAX_TEMP=100
while getopts "m:t:" o; do
  case "$o" in
    m) MINUTES="$OPTARG" ;;
    t) MAX_TEMP="$OPTARG" ;;
    *) echo "Usage: $0 [-m minutes] [-t max_cpu_temp_C] [output-dir]" >&2; exit 1 ;;
  esac
done
shift $((OPTIND - 1))

[[ "$(uname -s)" == "Linux" ]] || { echo "Linux only. On Windows use scripts/stress.ps1" >&2; exit 1; }
[[ "$MINUTES" =~ ^[0-9]+$ && "$MINUTES" -ge 1 ]] || { echo "minutes must be a positive integer" >&2; exit 1; }
[[ "$MAX_TEMP" =~ ^[0-9]+$ ]] || { echo "max temp must be an integer" >&2; exit 1; }

OUT_DIR="${1:-./stress-linux-$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$OUT_DIR"
CSV="$OUT_DIR/samples.csv"
IDLE=30; LOAD=$((MINUTES * 60)); COOL=60
NCPU="$(nproc)"

# --- sensor discovery -------------------------------------------------------
hw_by_name() { local n; for n in /sys/class/hwmon/hwmon*; do [[ "$(cat "$n/name" 2>/dev/null)" == "$1" ]] && { echo "$n"; return; }; done; return 0; }
CPU_HW="$(hw_by_name k10temp)"; CPU_TEMP_FILE=""
if [[ -n "$CPU_HW" ]]; then CPU_TEMP_FILE="$CPU_HW/temp1_input"; fi
if [[ -z "$CPU_TEMP_FILE" ]]; then
  CPU_HW="$(hw_by_name coretemp)"
  [[ -n "$CPU_HW" ]] && CPU_TEMP_FILE="$CPU_HW/temp1_input"
fi
[[ -n "$CPU_TEMP_FILE" && -r "$CPU_TEMP_FILE" ]] || { echo "No CPU temperature sensor (k10temp/coretemp) found." >&2; exit 1; }

PWR_FILE=""
GPU_HW="$(hw_by_name amdgpu)"
[[ -n "$GPU_HW" && -r "$GPU_HW/power1_average" ]] && PWR_FILE="$GPU_HW/power1_average"   # APU package power, uW
FAN_FILE=""
# Prefer the vendor driver (thinkpad); generic acpi_fan often reports 0 RPM.
for n in thinkpad dell_smm asus nct6775 ""; do
  for f in /sys/class/hwmon/hwmon*/fan1_input; do
    [[ -r "$f" ]] || continue
    [[ -z "$n" || "$(cat "$(dirname "$f")/name" 2>/dev/null)" == "$n" ]] && { FAN_FILE="$f"; break 2; }
  done
done

mapfile -t FREQ_FILES < <(ls /sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq 2>/dev/null)
[[ ${#FREQ_FILES[@]} -gt 0 ]] || { echo "No cpufreq data found." >&2; exit 1; }

AC="unknown"
for p in /sys/class/power_supply/A*; do [[ -r "$p/online" ]] && { [[ "$(cat "$p/online")" == 1 ]] && AC="yes" || AC="no"; break; }; done
PROFILE="$(cat /sys/firmware/acpi/platform_profile 2>/dev/null || echo n/a)"
GOV="$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || echo n/a)"
MODEL="$(cat /sys/devices/virtual/dmi/id/product_name 2>/dev/null || echo unknown)"
VER="$(cat /sys/devices/virtual/dmi/id/product_version 2>/dev/null || true)"
CPU_NAME="$(awk -F': ' '/model name/{print $2; exit}' /proc/cpuinfo)"

# --- load management --------------------------------------------------------
PIDS=()
stop_load() { local p; for p in ${PIDS[@]+"${PIDS[@]}"}; do kill "$p" 2>/dev/null || true; done; PIDS=(); }
trap 'stop_load' EXIT INT TERM

sample() { # phase elapsed
  local t f sum=0 n=0 mhz pw="" fan=""
  t=$(( $(cat "$CPU_TEMP_FILE") / 1000 ))
  for f in "${FREQ_FILES[@]}"; do sum=$((sum + $(cat "$f"))); n=$((n + 1)); done
  mhz=$((sum / n / 1000))
  [[ -n "$PWR_FILE" ]] && pw="$(awk '{printf "%.1f", $1/1000000}' "$PWR_FILE")"
  [[ -n "$FAN_FILE" ]] && fan="$(cat "$FAN_FILE")"
  echo "$2,$1,$t,$mhz,$pw,$fan" >> "$CSV"
  LAST_TEMP=$t
}

echo "elapsed_s,phase,cpu_temp_c,avg_mhz,pkg_power_w,fan_rpm" > "$CSV"
echo "Stress test on $MODEL: ${IDLE}s idle, ${MINUTES} min load on $NCPU threads, ${COOL}s cooldown. Abort at ${MAX_TEMP} C."
[[ "$AC" == "no" ]] && echo "WARNING: running on battery; results will not be comparable with plugged-in runs." >&2

ABORT=""
LAST_TEMP=0
total=$((IDLE + LOAD + COOL))
START=$SECONDS
for ((i = 0; i < total; i++)); do
  if   ((i < IDLE));        then phase=idle
  elif ((i < IDLE + LOAD)); then phase=load
  else                           phase=cooldown; fi
  if [[ "$phase" == load && ${#PIDS[@]} -eq 0 ]]; then
    for ((c = 0; c < NCPU; c++)); do yes > /dev/null & PIDS+=($!); done
  fi
  if [[ "$phase" == cooldown && ${#PIDS[@]} -gt 0 ]]; then stop_load; fi
  sample "$phase" "$i"
  if ((LAST_TEMP >= MAX_TEMP)); then
    ABORT="Aborted at ${i}s: CPU reached ${LAST_TEMP} C (limit ${MAX_TEMP} C)."
    echo "$ABORT" >&2
    break
  fi
  ((i % 30 == 0)) && printf '  %4ss %-8s %s C\n' "$i" "$phase" "$LAST_TEMP"
  sleep $(awk -v t=$((i + 1)) -v s=$((SECONDS - START)) 'BEGIN{d=t-s; if(d<0.05)d=0.05; printf "%.2f", d}')
done
stop_load

# --- report -----------------------------------------------------------------
stats() { # phase column -> "min avg max"
  awk -F, -v ph="$1" -v c="$2" 'NR>1 && $2==ph && $c!="" {s+=$c; n++; if(min==""||$c<min)min=$c; if($c>max)max=$c} END{if(n) printf "%.0f %.0f %.0f", min, s/n, max; else print "- - -"}' "$CSV"
}
read -r IDLE_MIN IDLE_AVG IDLE_MAX <<<"$(stats idle 3)"
read -r LT_MIN LT_AVG LT_MAX <<<"$(stats load 3)"
read -r LF_MIN LF_AVG LF_MAX <<<"$(stats load 4)"
read -r LP_MIN LP_AVG LP_MAX <<<"$(stats load 5)"
read -r LR_MIN LR_AVG LR_MAX <<<"$(stats load 6)"
read -r CT_MIN CT_AVG CT_MAX <<<"$(stats cooldown 3)"

# Clock drop: mean clock of the first 30 s of load vs the last 30 s of load.
read -r F_FIRST F_LAST <<<"$(awk -F, -v a="$IDLE" -v b="$((IDLE + LOAD))" '
  NR>1 && $2=="load" { if ($1 < a+30) {s1+=$4; n1++} if ($1 >= b-30) {s2+=$4; n2++} }
  END { if (n1 && n2) printf "%.0f %.0f", s1/n1, s2/n2; else print "0 0" }' "$CSV")"

FINDINGS=()
[[ -n "$ABORT" ]] && FINDINGS+=("**Test aborted early.** $ABORT Results below cover a shorter run.")
if ((F_FIRST > 0)); then
  DROP=$(( (F_FIRST - F_LAST) * 100 / F_FIRST ))
  if   ((DROP >= 15)); then FINDINGS+=("**Sustained clock drop of ${DROP}%** (${F_FIRST} MHz in the first 30 s of load, ${F_LAST} MHz in the last 30 s). This points to thermal or power limiting. Check the plot of temperature vs clock in \`samples.csv\`.")
  elif ((DROP >= 5)); then FINDINGS+=("Moderate clock drop of ${DROP}% during the run (${F_FIRST} to ${F_LAST} MHz). Likely normal boost decay, worth comparing with other machines.")
  else FINDINGS+=("No meaningful clock drop under sustained load (${F_FIRST} to ${F_LAST} MHz, ${DROP}%).")
  fi
fi
[[ "$LT_MAX" != "-" ]] && ((LT_MAX >= 95)) && FINDINGS+=("CPU peaked at ${LT_MAX} C, close to the thermal limit of most laptop CPUs.")
[[ "$LT_MAX" != "-" ]] && ((LT_MAX < 85)) && FINDINGS+=("CPU stayed below 85 C (peak ${LT_MAX} C): thermals have headroom.")
[[ "$AC" == "no" ]] && FINDINGS+=("Run on battery power: clocks and power limits are usually lower than when plugged in.")

{
  echo "# Stress test: $MODEL ${VER:+($VER)}"
  echo
  echo "* **Date:** $(date +%F)"
  echo "* **CPU:** $CPU_NAME ($NCPU threads)"
  echo "* **Kernel:** $(uname -r)"
  echo "* **Governor / platform profile:** $GOV / $PROFILE"
  echo "* **On AC power:** $AC"
  echo "* **Test:** ${IDLE}s idle, ${MINUTES} min load on all threads (\`yes\`), ${COOL}s cooldown, 1 Hz sampling"
  echo "* **Limitations:** no wall-power meter, so power is the package power reported by the kernel (not wall draw); ambient temperature not recorded; synthetic integer load, not a vendor-grade benchmark"
  echo
  echo "## Results"
  echo "| Phase | CPU temp min/avg/max (C) | Avg clock min/avg/max (MHz) | Package power min/avg/max (W) | Fan min/avg/max (RPM) |"
  echo "| :--- | :--- | :--- | :--- | :--- |"
  echo "| Idle | $IDLE_MIN / $IDLE_AVG / $IDLE_MAX | - | - | - |"
  echo "| Load | $LT_MIN / $LT_AVG / $LT_MAX | $LF_MIN / $LF_AVG / $LF_MAX | $LP_MIN / $LP_AVG / $LP_MAX | $LR_MIN / $LR_AVG / $LR_MAX |"
  echo "| Cooldown | $CT_MIN / $CT_AVG / $CT_MAX | - | - | - |"
  echo
  echo "## Findings"
  for f in "${FINDINGS[@]}"; do echo "* $f"; done
  echo
  echo "Raw data: \`samples.csv\`."
} > "$OUT_DIR/report.md"

echo
cat "$OUT_DIR/report.md"
