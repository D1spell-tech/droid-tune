#!/usr/bin/env bash
set -u

run_diagnostics() {
  local diag="$1" reg="$2"
  local model device market brand android hyper_candidate hyper firmware_origin target_model
  local build_type build_tags verified_boot fingerprint vbmeta_state miui
  mkdir -p "$diag"
  info "Свойства устройства и признаки прошивки..."

  model="$(device_prop ro.product.model)"
  device="$(device_prop ro.product.device)"
  market="$(device_prop ro.product.marketname)"
  brand="$(device_prop ro.product.brand)"
  build_type="$(device_prop ro.build.type)"
  build_tags="$(device_prop ro.build.tags)"
  verified_boot="$(device_prop ro.boot.verifiedbootstate)"
  fingerprint="$(device_prop ro.build.fingerprint)"
  vbmeta_state="$(device_prop ro.boot.vbmeta.device_state)"
  hyper_candidate="$(device_prop ro.mi.os.version.name)"
  miui="$(device_prop ro.miui.ui.version.name)"
  firmware_origin="unverified"
  hyper=""

  if [[ "$(printf '%s' "$brand" | tr '[:upper:]' '[:lower:]')" == "xiaomi" &&
        "$build_type" == "user" &&
        "$build_tags" == "release-keys" &&
        "$verified_boot" == "green" &&
        "$fingerprint" == Xiaomi/* &&
        "$hyper_candidate" =~ ^OS[0-9] ]]; then
    firmware_origin="official_markers"
    hyper="$hyper_candidate"
  elif [[ "$(printf '%s' "$brand" | tr '[:upper:]' '[:lower:]')" != "xiaomi" ]]; then
    firmware_origin="not_xiaomi"
  fi

  {
    printf 'model=%s\n' "$model"
    printf 'marketname=%s\n' "$market"
    printf 'device=%s\n' "$device"
    printf 'brand=%s\n' "$brand"
    printf 'android=%s\n' "$(device_prop ro.build.version.release)"
    printf 'sdk=%s\n' "$(device_prop ro.build.version.sdk)"
    printf 'hyperos_name=%s\n' "$hyper"
    printf 'hyperos_candidate=%s\n' "$hyper_candidate"
    printf 'miui_ver=%s\n' "$miui"
    printf 'firmware_origin=%s\n' "$firmware_origin"
    printf 'build_type=%s\n' "$build_type"
    printf 'build_tags=%s\n' "$build_tags"
    printf 'verified_boot=%s\n' "$verified_boot"
    printf 'vbmeta_device_state=%s\n' "$vbmeta_state"
    printf 'fingerprint=%s\n' "$fingerprint"
    printf 'build_id=%s\n' "$(device_prop ro.build.id)"
    printf 'security_patch=%s\n' "$(device_prop ro.build.version.security_patch)"
    printf 'abi=%s\n' "$(device_prop ro.product.cpu.abi)"
    printf 'abi64=%s\n' "$(device_prop ro.product.cpu.abilist64)"
  } | tee "$diag/props.txt"

  brand="$(printf '%s' "$brand" | tr '[:upper:]' '[:lower:]')"
  android="$(device_prop ro.build.version.release)"

  info "Батарея и здоровье аккумулятора (read-only)..."
  sh_exec 'dumpsys battery' > "$diag/battery.txt" 2>&1 || true
  sh_exec '
    for f in capacity temp health status cycle_count charge_full charge_full_design current_now voltage_now technology; do
      p="/sys/class/power_supply/battery/$f"
      if [ -r "$p" ]; then
        v=$(cat "$p" 2>/dev/null)
        [ -n "$v" ] && printf "%s=%s\n" "$f" "$v"
      fi
    done
  ' > "$diag/battery_sysfs.txt" 2>&1 || true
  sh_exec "dumpsys batterystats --charged 2>/dev/null | grep -A 45 'Estimated power use' | head -n 55" > "$diag/battery_drain.txt" 2>&1 || true

  info "Память, процессы и CPU..."
  sh_exec 'cat /proc/meminfo' > "$diag/meminfo.txt" 2>&1 || true
  sh_exec 'cat /proc/pressure/memory 2>/dev/null' > "$diag/pressure_memory.txt" 2>&1 || true
  sh_exec 'cat /proc/loadavg; printf "cores=%s\n" "$(grep -c "^processor" /proc/cpuinfo 2>/dev/null)"' > "$diag/cpu_summary.txt" 2>&1 || true
  sh_exec 'dumpsys cpuinfo | head -n 100' > "$diag/cpuinfo.txt" 2>&1 || true
  sh_exec 'top -n 1 -b -s cpu 2>/dev/null | head -n 80 || top -n 1 -b | head -n 80' > "$diag/top.txt" 2>&1 || true
  sh_exec 'ps -A -o PID,USER,STAT,NAME | head -n 100' > "$diag/processes.txt" 2>&1 || true
  sh_exec "dumpsys activity processes | grep -i -m 40 'Proc #\\|cached\\|service'" > "$diag/activity_processes.txt" 2>&1 || true
  sh_exec "dumpsys power | grep -i -A 16 'Wake Locks' | head -n 50" > "$diag/wakelocks.txt" 2>&1 || true
  sh_exec "dumpsys jobscheduler | grep -i -m 30 'quota'" > "$diag/jobscheduler_quota.txt" 2>&1 || true
  sh_exec 'dumpsys deviceidle | head -n 40' > "$diag/deviceidle.txt" 2>&1 || true

  info "Термодатчики и системный thermal status..."
  sh_exec 'dumpsys thermalservice' > "$diag/thermalservice.txt" 2>&1 || true
  sh_exec '
    for z in /sys/class/thermal/thermal_zone*; do
      [ -d "$z" ] || continue
      [ -r "$z/temp" ] || continue
      ty=$(cat "$z/type" 2>/dev/null)
      tv=$(cat "$z/temp" 2>/dev/null)
      [ -n "$tv" ] && printf "%s|%s|%s\n" "$z" "$ty" "$tv"
    done
  ' > "$diag/thermal_zones.txt" 2>&1 || true
  if ! awk -F'|' 'NF >= 3 && $3 ~ /^[0-9]+([.][0-9]+)?$/ { found=1 } END { exit(found ? 0 : 1) }' "$diag/thermal_zones.txt"; then
    sed -nE 's/.*mValue=([0-9]+([.][0-9]+)?).*mName=([^,} ]+).*/thermalservice|\3|\1/p' \
      "$diag/thermalservice.txt" >> "$diag/thermal_zones.txt" 2>/dev/null || true
  fi

  sh_exec 'df -k /data' > "$diag/storage.txt" 2>&1 || true
  sh_exec '
    for f in /sys/class/mmc_host/mmc0/mmc0:*/life_time /sys/class/mmc_host/mmc0/mmc0:*/pre_eol_info; do
      [ -r "$f" ] || continue
      printf "%s=%s\n" "emmc_$(basename "$f")" "$(cat "$f" 2>/dev/null)"
    done
    for f in /sys/devices/platform/*/health_descriptor/life_time_estimation_a /sys/devices/platform/*/health_descriptor/life_time_estimation_b; do
      [ -r "$f" ] || continue
      printf "%s=%s\n" "ufs_$(basename "$f")" "$(cat "$f" 2>/dev/null)"
    done
  ' > "$diag/storage_health.txt" 2>&1 || true

  info "Проверка привилегий..."
  {
    printf 'mode=%s\n' "$MODE"
    printf 'id=%s\n' "$(sh_exec 'id')"
    if [[ "$MODE" == shizuku ]]; then printf 'rish_whoami=%s\n' "$(sh_exec 'whoami')"; fi
    if [[ "$MODE" == adb ]]; then printf 'adb_state=%s\n' "$(adb_get_state)"; fi
  } | tee "$diag/privileges.txt"

  info "Список установленных пакетов..."
  sh_exec 'pm list packages -f --user 0' > "$diag/packages_before.txt" 2>&1 || true
  ok "Пакетов: $(wc -l < "$diag/packages_before.txt" | tr -d ' ')"

  info "Текущие настройки (read-only)..."
  {
    for k in animator_duration_scale window_animation_scale transition_animation_scale \
             private_dns_mode private_dns_specifier cached_apps_freezer disable_hw_overlay; do
      printf 'global|%s|%s\n' "$k" "$(sh_exec "settings get global $k")"
    done
    printf 'device_config|use_freezer|%s\n' "$(sh_exec 'device_config get activity_manager use_freezer')"
  } | tee "$diag/settings_current.txt"

  info "Рекомендации по реестру $reg..."
  local found=0 line pkg act desc
  : > "$diag/recommendations.txt"
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="$(printf '%s' "$line" | tr -d '\r')"
    [[ -z "$line" || "$line" == \#* ]] && continue
    IFS='|' read -r pkg act desc <<< "$line"
    [[ "$act" == "critical" ]] && continue
    if package_exists "$pkg"; then
      printf '%s|%s|%s\n' "$pkg" "$act" "$desc" | tee -a "$diag/recommendations.txt"
      ((found++))
    fi
  done < "$reg"
  ok "Найдено пакетов из реестра: $found"

  target_model=0
  [[ "$model" == *"14T"* || "$market" == *"14T"* ]] && target_model=1
  if [[ "$brand" != "xiaomi" || "$target_model" != "1" ||
        "$device" != "degas" || "$android" != "16" ||
        "$firmware_origin" != "official_markers" || "$hyper" != OS3* ]]; then
    warn "Профиль пакетов рассчитан на Xiaomi 14T (degas) / официальные маркеры HyperOS 3 / Android 16. Для другого устройства apply заблокирован без --allow-unsupported-device."
  fi
  if [[ "$firmware_origin" == "official_markers" ]]; then
    log "Обнаружена Xiaomi-прошивка с признаками официальной production-сборки: HyperOS '$hyper'."
  elif [[ "$brand" == "xiaomi" ]]; then
    warn "Версия HyperOS не подтверждена маркерами production-сборки: '$hyper_candidate'."
  else
    log "HyperOS: не применяется — производитель устройства не Xiaomi."
  fi
  log "Обнаружено: $model · $device · Android $android · режим $MODE"

  info "Сводная оценка состояния..."
  write_system_assessment "$diag"
}
