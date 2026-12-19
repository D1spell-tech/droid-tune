#!/usr/bin/env bash
set -u
run_diagnostics() {
  local diag="$1" reg="$2" o
  mkdir -p "$diag"; info "Сбор свойств устройства..."
  {
    printf 'model=%s\n'          "$(device_prop ro.product.model)"
    printf 'marketname=%s\n'     "$(device_prop ro.product.marketname)"
    printf 'device=%s\n'         "$(device_prop ro.product.device)"
    printf 'brand=%s\n'          "$(device_prop ro.product.brand)"
    printf 'android=%s\n'        "$(device_prop ro.build.version.release)"
    printf 'sdk=%s\n'            "$(device_prop ro.build.version.sdk)"
    printf 'hyperos_name=%s\n'   "$(device_prop ro.mi.os.version.name)"
    printf 'hyperos_ver=%s\n'    "$(device_prop ro.mi.os.version.code)"
    printf 'miui_ver=%s\n'       "$(device_prop ro.miui.ui.version.name)"
    printf 'build_id=%s\n'       "$(device_prop ro.build.id)"
    printf 'security_patch=%s\n' "$(device_prop ro.build.version.security_patch)"
    printf 'abi=%s\n'            "$(device_prop ro.product.cpu.abi)"
    printf 'abi64=%s\n'          "$(device_prop ro.product.cpu.abilist64)"
  } | tee "$diag/props.txt"
  local model device brand android hyper dns_note
  model="$(grep '^model=' "$diag/props.txt" | cut -d= -f2-)"
  device="$(grep '^device=' "$diag/props.txt" | cut -d= -f2-)"
  brand="$(grep '^brand=' "$diag/props.txt" | cut -d= -f2- | tr '[:upper:]' '[:lower:]')"
  android="$(grep '^android=' "$diag/props.txt" | cut -d= -f2-)"
  hyper="$(grep '^hyperos_name=' "$diag/props.txt" | cut -d= -f2-)"
  [[ -z "$hyper" ]] && hyper="$(grep '^miui_ver=' "$diag/props.txt" | cut -d= -f2-)"

  info "Память / хранилище..."
  o="$(sh_exec "cat /proc/meminfo | grep -E 'MemTotal|MemAvailable'; df -h /data | tail -n 1")"
  log "$o"; printf '%s\n' "$o" > "$diag/mem_storage.txt"

  info "Проверка привилегий..."
  {
    printf 'mode=%s\n' "$MODE"; printf 'id=%s\n' "$(sh_exec 'id')"
    [[ "$MODE" == shizuku ]] && printf 'rish_whoami=%s\n' "$(sh_exec 'whoami')"
    [[ "$MODE" == adb ]] && printf 'adb_state=%s\n' "$(adb_get_state)"
  } | tee "$diag/privileges.txt"

  info "Список пакетов → diagnostics/packages_before.txt"
  sh_exec "pm list packages -f --user 0" > "$diag/packages_before.txt"
  ok "Пакетов: $(wc -l < "$diag/packages_before.txt" | tr -d ' ')"

  info "Фоновые процессы / wakelocks / job quotas (read-only)..."
  sh_exec "ps -A -o PID,USER,STAT,NAME | head -n 80" > "$diag/processes.txt"
  sh_exec "dumpsys activity processes | grep -i -m 25 'Proc #\|cached\|service'" > "$diag/activity_processes.txt" || true
  sh_exec "dumpsys power | grep -i -A 12 'Wake Locks' | head -n 40" > "$diag/wakelocks.txt" || true
  sh_exec "dumpsys jobscheduler | grep -i -m 25 'quota'" > "$diag/jobscheduler_quota.txt" || true
  sh_exec "dumpsys deviceidle | head -n 30" > "$diag/deviceidle.txt" || true
  sh_exec "appops get-for-package --user 0 com.android.shell 2>/dev/null | head -n 20" > "$diag/appops_probe.txt" || true
  log "  Android 16: OVERRIDE_QUOTA_ENFORCEMENT_TO_TOP_STARTED_JOBS НЕ применяется (отладочный compat-флаг)."
  log "  Упор на appops RUN_IN_BACKGROUND / RUN_ANY_IN_BACKGROUND."

  info "Текущие настройки (read-only)..."
  {
    for k in animator_duration_scale window_animation_scale transition_animation_scale \
             private_dns_mode private_dns_specifier cached_apps_freezer disable_hw_overlay; do
      printf 'global|%s|%s\n' "$k" "$(sh_exec "settings get global $k")"
    done
    printf 'device_config|use_freezer|%s\n' "$(sh_exec 'device_config get activity_manager use_freezer')"
  } | tee "$diag/settings_current.txt"

  info "Рекомендации по реестру $reg"
  local found=0 line pkg act desc
  : > "$diag/recommendations.txt"
  while IFS= read -r line; do
    [[ -z "$line" || "$line" == \#* ]] && continue
    line="${line%$'\r'}"
    IFS='|' read -r pkg act desc <<<"$line"
    [[ "$act" == "critical" ]] && continue
    if package_exists "$pkg"; then
      printf '%s|%s|%s\n' "$pkg" "$act" "$desc" | tee -a "$diag/recommendations.txt"; ((found++))
    fi
  done < "$reg"
  ok "Найдено «мусорных» пакетов: $found"
  log "  Будут применены: debloat (uninstall -k → disable-user → appops fallback), appops-квоты,"
  dns_note="${PRIVATE_DNS:-не изменяется}"
  log "  cached_apps_freezer, анимации 0.5, Private DNS $dns_note, trim-caches."
  if { [[ "$brand" != "xiaomi" && "$brand" != "redmi" && "$brand" != "poco" ]] || [[ "$android" != "16" ]] || [[ "$hyper" != *"3"* ]]; }; then
    warn "Профиль рассчитан на Xiaomi/Redmi/POCO с HyperOS 3 / Android 16. Для другого устройства перед apply требуется отдельная проверка и --allow-unsupported-device."; fi
  [[ "$android" == "16" ]] || warn "Android '$android' (ожидался 16) — ключи зондируются, не по версии."
  log "Обнаружено: $model · HyperOS '$hyper' · Android $android · режим $MODE"
}
