#!/usr/bin/env bash
# Heuristic snapshot score. Missing metrics are excluded from the denominator.
set -u

_diag_kv() {
  local file="$1" key="$2"
  [ -r "$file" ] || return 0
  awk -F= -v key="$key" '$1 == key { sub(/^[^=]*=/, ""); print; exit }' "$file"
}

_diag_dump_value() {
  local file="$1" key="$2"
  [ -r "$file" ] || return 0
  awk -F: -v key="$key" 'tolower($1) ~ "^[[:space:]]*" tolower(key) "[[:space:]]*$" {
    sub(/^[^:]*:[[:space:]]*/, ""); print; exit
  }' "$file"
}

_diag_value_or_unavailable() {
  if [ -n "$1" ]; then printf '%s' "$1"; else printf 'unavailable'; fi
}

_diag_score_input() {
  if [ -n "$1" ]; then printf '%s' "$1"; else printf '%s' '-1'; fi
}

write_system_assessment() {
  local diag="$1"
  local level_raw battery_temp_raw battery_temp battery_health battery_status
  local cycle_count charge_full charge_design capacity_health thermal_status
  local thermal_count hottest thermal_list storage_health_lines mem_total mem_available mem_available_pct psi_full
  local loadavg cores load_per_core storage_pct score_result overall_score coverage timestamp history_file history_score

  level_raw="$(_diag_dump_value "$diag/battery.txt" level)"
  battery_temp_raw="$(_diag_dump_value "$diag/battery.txt" temperature)"
  battery_health="$(_diag_dump_value "$diag/battery.txt" health)"
  battery_status="$(_diag_dump_value "$diag/battery.txt" status)"
  battery_temp=""
  if [[ "$battery_temp_raw" =~ ^[0-9]+$ ]] && (( battery_temp_raw > 0 )); then
    battery_temp="$(awk -v n="$battery_temp_raw" 'BEGIN { printf "%.1f", n / 10 }')"
  fi

  cycle_count="$(_diag_kv "$diag/battery_sysfs.txt" cycle_count)"
  charge_full="$(_diag_kv "$diag/battery_sysfs.txt" charge_full)"
  charge_design="$(_diag_kv "$diag/battery_sysfs.txt" charge_full_design)"
  capacity_health=""
  if [[ "$charge_full" =~ ^[0-9]+$ && "$charge_design" =~ ^[0-9]+$ ]] && (( charge_full > 0 && charge_design > 0 )); then
    capacity_health="$(awk -v f="$charge_full" -v d="$charge_design" 'BEGIN { printf "%.1f", (f / d) * 100 }')"
  fi

  thermal_status=""
  if [ -r "$diag/thermalservice.txt" ]; then
    thermal_status="$(grep -iE 'thermal status|mStatus[=:]' "$diag/thermalservice.txt" 2>/dev/null |
      sed -nE 's/.*(thermal status|mStatus)[^0-9]*([0-6]).*/\2/ip' | head -n 1)"
  fi

  thermal_count=0
  hottest=""
  thermal_list=""
  if [ -r "$diag/thermal_zones.txt" ]; then
    thermal_count="$(awk -F'|' 'NF >= 3 && $3 ~ /^-?[0-9]+$/ { n++ } END { print n+0 }' "$diag/thermal_zones.txt")"
    hottest="$(awk -F'|' '
      NF >= 3 && $3 ~ /^-?[0-9]+$/ {
        t=$3+0; if (t > 200 || t < -200) t=t/1000
        if (t > max && t < 150) { max=t; name=$2 }
      }
      END { if (max > 0) printf "%s|%.1f", name, max }
    ' "$diag/thermal_zones.txt")"
    thermal_list="$(awk -F'|' '
      NF >= 3 && $3 ~ /^-?[0-9]+$/ {
        t=$3+0; if (t > 200 || t < -200) t=t/1000
        if (t > 0 && t < 150) printf "  %s: %.1f C\n", $2, t
      }' "$diag/thermal_zones.txt" | head -n 12)"
  fi
  storage_health_lines=""
  if [ -r "$diag/storage_health.txt" ]; then
    storage_health_lines="$(sed -n '1,12p' "$diag/storage_health.txt")"
  fi

  mem_total="$(awk '$1=="MemTotal:" {print $2; exit}' "$diag/meminfo.txt" 2>/dev/null)"
  mem_available="$(awk '$1=="MemAvailable:" {print $2; exit}' "$diag/meminfo.txt" 2>/dev/null)"
  mem_available_pct=""
  if [[ "$mem_total" =~ ^[0-9]+$ && "$mem_available" =~ ^[0-9]+$ ]] && (( mem_total > 0 )); then
    mem_available_pct="$(awk -v a="$mem_available" -v t="$mem_total" 'BEGIN { printf "%.1f", 100*a/t }')"
  fi
  psi_full=""
  if [ -r "$diag/pressure_memory.txt" ]; then
    psi_full="$(awk '/^full / { for (i=1; i<=NF; i++) if ($i ~ /^avg10=/) { sub("avg10=", "", $i); print $i; exit } }' "$diag/pressure_memory.txt")"
  fi

  loadavg="$(awk 'NR==1 {print $1; exit}' "$diag/cpu_summary.txt" 2>/dev/null)"
  cores="$(_diag_kv "$diag/cpu_summary.txt" cores)"
  load_per_core=""
  if [[ "$loadavg" =~ ^[0-9]+([.][0-9]+)?$ && "$cores" =~ ^[0-9]+$ ]] && (( cores > 0 )); then
    load_per_core="$(awk -v l="$loadavg" -v c="$cores" 'BEGIN { printf "%.3f", l/c }')"
  fi

  storage_pct=""
  if [ -r "$diag/storage.txt" ]; then
    storage_pct="$(awk 'NR > 1 && ($NF=="/data" || $NF ~ /^\/data\//) {
      for (i=1; i<=NF; i++) if ($i ~ /^[0-9]+%$/) { sub(/%/, "", $i); print $i; exit }
    }' "$diag/storage.txt")"
  fi

  score_result="$(awk -v cap="$(_diag_score_input "$capacity_health")" \
    -v bt="$(_diag_score_input "$battery_temp")" \
    -v ts="$(_diag_score_input "$thermal_status")" \
    -v psi="$(_diag_score_input "$psi_full")" \
    -v cpu_load="$(_diag_score_input "$load_per_core")" \
    -v disk="$(_diag_score_input "$storage_pct")" '
    function add(s,w) { total += s*w; weight += w }
    BEGIN {
      if (cap >= 0) { s=cap>=90?100:(cap>=80?80:(cap>=70?55:25)); add(s,10) }
      if (bt >= 0) { s=bt<=35?100:(bt<=40?80:(bt<=45?55:25)); add(s,10) }
      if (ts >= 0 && ts <= 6) { s=ts==0?100:(ts==1?90:(ts==2?70:(ts==3?45:(ts==4?25:5)))); add(s,20) }
      if (psi >= 0) { s=psi<=0.1?100:(psi<=1?80:(psi<=5?55:25)); add(s,20) }
      if (cpu_load >= 0) { s=cpu_load<=0.5?100:(cpu_load<=1?80:(cpu_load<=2?55:30)); add(s,20) }
      if (disk >= 0) { s=disk<=80?100:(disk<=90?80:(disk<=95?55:25)); add(s,20) }
      if (weight > 0) printf "%.0f|%.0f", total/weight, weight; else printf "n/a|0"
    }')"
  IFS='|' read -r overall_score coverage <<< "$score_result"

  {
    echo "SYSTEM CONDITION ASSESSMENT — heuristic snapshot, not a benchmark"
    echo
    printf 'Battery level: %s%%\n' "$(_diag_value_or_unavailable "$level_raw")"
    printf 'Battery temperature: %s C\n' "$(_diag_value_or_unavailable "$battery_temp")"
    printf 'Battery health status (Android): %s\n' "$(_diag_value_or_unavailable "$battery_health")"
    printf 'Battery status: %s\n' "$(_diag_value_or_unavailable "$battery_status")"
    printf 'Cycle count: %s\n' "$(_diag_value_or_unavailable "$cycle_count")"
    printf 'Estimated capacity vs design: %s%%\n' "$(_diag_value_or_unavailable "$capacity_health")"
    echo
    printf 'Readable thermal zones: %s\n' "$thermal_count"
    if [ -n "$hottest" ]; then printf 'Highest thermal zone (name|C): %s\n' "$hottest"; else echo "Highest thermal zone: unavailable"; fi
    printf 'Android thermal status (0=none, 6=shutdown): %s\n' "$(_diag_value_or_unavailable "$thermal_status")"
    if [ -n "$thermal_list" ]; then
      echo "Thermal zone readings (first 12):"
      printf '%s\n' "$thermal_list"
    fi
    echo
    if [[ "$mem_total" =~ ^[0-9]+$ && "$mem_available" =~ ^[0-9]+$ ]]; then
      printf 'RAM total / available: %.0f / %.0f MB\n' "$((mem_total / 1024))" "$((mem_available / 1024))"
      printf 'MemAvailable: %s%% of total\n' "$(_diag_value_or_unavailable "$mem_available_pct")"
    else
      echo "RAM: unavailable"
    fi
    printf 'Memory PSI full avg10: %s%%\n' "$(_diag_value_or_unavailable "$psi_full")"
    printf 'CPU load average (1 min): %s\n' "$(_diag_value_or_unavailable "$loadavg")"
    printf 'Logical CPU cores: %s\n' "$(_diag_value_or_unavailable "$cores")"
    printf 'Load average per core: %s\n' "$(_diag_value_or_unavailable "$load_per_core")"
    printf 'Data partition usage: %s%%\n' "$(_diag_value_or_unavailable "$storage_pct")"
    if [ -n "$storage_health_lines" ]; then
      echo "Readable storage health descriptors (raw):"
      printf '%s\n' "$storage_health_lines"
    else
      echo "Storage health descriptors: unavailable or restricted"
    fi
    if [ -s "$diag/cpuinfo.txt" ]; then
      echo
      echo "Top CPU consumers (raw dumpsys cpuinfo, first 12 lines):"
      sed -n '1,12p' "$diag/cpuinfo.txt"
    fi
    echo
    if [ "$overall_score" = "n/a" ]; then
      echo "Overall condition score: unavailable (not enough readable metrics)"
      echo "Data coverage: 0/100 weighted points"
    else
      printf 'Overall condition score: %s/100\n' "$overall_score"
      printf 'Data coverage: %s/100 weighted points\n' "$coverage"
      if (( coverage < 50 )); then
        echo "Confidence: LOW — too many metrics are unavailable."
      elif (( coverage < 75 )); then
        echo "Confidence: LIMITED — interpret this as a rough snapshot."
      else
        echo "Confidence: BETTER — still a heuristic, not a health certification."
      fi
    fi
    echo
    echo "Interpretation limits:"
    echo "- RAM occupancy and process count are not, by themselves, proof of a problem."
    echo "- Thermal sensor names and thresholds are hardware-specific."
    echo "- Missing battery capacity data is not treated as a fault."
    echo "- This score describes the current snapshot; it does not prove optimization or speed."
  } > "$diag/assessment.txt"

  # Keep a lightweight timeline of repeated read-only diagnosis runs.
  history_file="$diag/history.csv"
  if [ ! -f "$history_file" ]; then
    printf 'timestamp,battery_temp_c,battery_capacity_pct,battery_cycles,thermal_status,mem_available_pct,memory_psi_full_avg10,load_avg_per_core,data_used_pct,score,coverage\n' > "$history_file"
  fi
  timestamp="$(date '+%Y-%m-%dT%H:%M:%S%z' 2>/dev/null || date)"
  history_score="$overall_score"
  [ "$history_score" = "n/a" ] && history_score=""
  printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' \
    "$timestamp" "$battery_temp" "$capacity_health" "$cycle_count" "$thermal_status" \
    "$mem_available_pct" "$psi_full" "$load_per_core" "$storage_pct" "$history_score" "$coverage" \
    >> "$history_file"

  awk -F, '
    NR == 1 { next }
    {
      observations++
      for (i=2; i<=11; i++) {
        if ($i ~ /^-?[0-9]+([.][0-9]+)?$/) {
          value=$i+0
          count[i]++
          sum[i]+=value
          if (!(i in min) || value < min[i]) min[i]=value
          if (!(i in max) || value > max[i]) max[i]=value
        }
      }
    }
    END {
      print "READ-ONLY DIAGNOSTIC HISTORY"
      printf "Observations: %d\\n", observations
      split("Battery temp C|Battery capacity %|Battery cycles|Thermal status|RAM available %|Memory PSI full avg10 %|CPU load per core|Data used %|Condition score|Data coverage", labels, /[|]/)
      for (i=2; i<=11; i++) {
        if (count[i] > 0) {
          printf "%s: n=%d mean=%.2f min=%.2f max=%.2f\\n", labels[i-1], count[i], sum[i]/count[i], min[i], max[i]
        } else {
          printf "%s: unavailable\\n", labels[i-1]
        }
      }
      print "These are repeated snapshots, not a controlled benchmark."
    }
  ' "$history_file" > "$diag/history_summary.txt"

  cat "$diag/assessment.txt"
  cat "$diag/history_summary.txt"
}
