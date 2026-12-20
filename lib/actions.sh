#!/usr/bin/env bash
set -u

# Жёсткий guard НЕЗАВИСИМО от реестра.
is_critical() {
  case "$1" in
    com.google.android.gms|com.google.android.gsf|com.android.vending|com.android.phone|\
    com.android.providers.telephony|com.android.settings|com.android.systemui|\
    com.miui.securitycenter|com.miui.home|com.miui.rom|com.miui.notification|\
    com.xiaomi.finddevice|com.xiaomi.joyose|com.android.updater|com.xiaomi.ota|\
    com.miui.miwallpaper|com.android.server.telecom|com.google.android.gms.persistent|\
    com.xiaomi.xmsf|com.miui.core|com.miui.system)
      return 0 ;;
    *) return 1 ;;
  esac
}
load_registry() {
  local f="$1" line
  [[ -r "$f" ]] || die "Реестр не найден: $f"
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ -z "$line" || "$line" == \#* ]] && continue
    [[ "$line" =~ ^[A-Za-z0-9._]+\|(safe_to_remove|disable_only|critical)\| ]] || {
      warn "Некорректная строка реестра: $line"; continue; }
    printf '%s\n' "$line"
  done < "$f"
}

debloat_one() { # → uninstalled|disabled|appops_only|skipped
  local pkg="$1" act="$2" o o2
  safe_token "$pkg" || { warn "Имя пакета отклонено: $pkg"; echo skipped; return; }
  if [[ "$act" == "disable_only" ]]; then
    o="$(sh_exec "pm disable-user --user 0 '$pkg'")"
    if [[ "$o" == *"disabled"* || "$o" == *"Success"* || -z "$o" ]]; then
      printf 'disabled|%s\n' "$pkg" >> "$SNAP_DIR/state.tsv"; ok "disabled-user: $pkg"; echo disabled; return; fi
    warn "disable-user $pkg: ${o:0:140}"; echo skipped; return
  fi
  o="$(sh_exec "pm uninstall -k --user 0 '$pkg'")"; local rc=$?
  if [[ "$rc" -eq 0 && ( "$o" == *"Success"* || -z "$o" ) ]]; then
    printf 'uninstalled|%s\n' "$pkg" >> "$SNAP_DIR/state.tsv"; ok "uninstall -k --user 0: $pkg"; echo uninstalled; return
  fi
  warn "uninstall $pkg → ${o:0:140}"
  if [[ "$o" == *"DELETE_FAILED_USER_RESTRICTED"* || "$o" == *"DELETE_FAILED"* || "$rc" -ne 0 ]]; then
    info "fallback: pm disable-user --user 0 $pkg"
    o2="$(sh_exec "pm disable-user --user 0 '$pkg'")"
    if [[ "$o2" == *"disabled"* || "$o2" == *"Success"* || -z "$o2" ]]; then
      printf 'disabled|%s\n' "$pkg" >> "$SNAP_DIR/state.tsv"; ok "disabled-user: $pkg"; echo disabled; return; fi
    info "fallback 2: appops ignore для $pkg"
    appops_apply "$pkg" RUN_IN_BACKGROUND ignore || true
    appops_apply "$pkg" RUN_ANY_IN_BACKGROUND ignore || true
    echo appops_only; return
  fi
  echo skipped
}

restrict_background() {
  local line pkg act desc n=0
  for line in "$@"; do
    IFS='|' read -r pkg act desc <<<"$line"
    [[ "$act" == "critical" ]] && continue
    is_critical "$pkg" && continue
    package_exists "$pkg" || continue
    appops_apply "$pkg" RUN_IN_BACKGROUND ignore || true
    appops_apply "$pkg" RUN_ANY_IN_BACKGROUND ignore || true
    ((n++))
  done
  ok "appops-ограничения применены к $n пакетам (мессенджеры/банки/критические не тронуты)"
}
freezer_probe_and_apply() {
  local cfg controllers frozen
  cfg="$(sh_exec 'device_config get activity_manager_native_boot use_freezer 2>/dev/null' | head -n1)"
  controllers="$(sh_exec 'cat /sys/fs/cgroup/cgroup.controllers 2>/dev/null' | head -n1)"
  frozen="$(sh_exec "dumpsys activity | grep -A 20 'Apps frozen:' | head -n 22" | head -n 22)"
  info "App freezer (только чтение): activity_manager_native_boot/use_freezer='${cfg:-unavailable}', cgroup.controllers='${controllers:-unavailable}'"
  if [[ "$cfg" == "true" && " $controllers " == *" freezer "* ]]; then
    ok "App freezer включён и cgroup v2 freezer доступен."
  else
    info "App freezer автоматически не включаем: требуется подтверждение поддержки ядра и тестирование на устройстве."
  fi
  if [[ -n "$frozen" ]]; then
    printf '%s\n' "$frozen" > "$DIAG/freezer_active.txt"
  fi
}
apply_tweaks() {
  local dry="$1" dns="$2" compile="$3" overlay="$4" trim_caches="$5" o
  [[ "$dry" -eq 1 ]] && {
    info "[dry] DNS=${dns:-без изменений}, анимации=0, disable_hw_overlay=${overlay}, trim-caches=${trim_caches}"
    return
  }
  safe_token "$dns" || { warn "DNS '$dns' отклонён, пропуск Private DNS"; dns=""; }
  if [[ -n "$dns" ]]; then
    settings_apply global private_dns_mode hostname || true
    settings_apply global private_dns_specifier "$dns" || true
  else
    info "Private DNS не меняется (передайте --dns=HOST для настройки)."
  fi
  for k in animator_duration_scale window_animation_scale transition_animation_scale; do
    settings_apply global "$k" 0 || true
  done
  if [[ "$overlay" -eq 1 ]]; then
    warn "disable_hw_overlay=1 включён вручную; эффект зависит от GPU/HWC и может увеличить расход."
    settings_apply global disable_hw_overlay 1 || true
  else
    info "disable_hw_overlay не трогаем (opt-in: --force-overlay-disable)"
  fi
  if [[ "$trim_caches" -eq 1 ]]; then
    warn "pm trim-caches удаляет пересоздаваемые кэши; возможны более медленные первые запуски приложений."
    o="$(sh_exec 'pm trim-caches 999999999')"
    [[ "$o" == *"Error"* || "$o" == *"Unknown"* ]] && warn "trim-caches: ${o:0:140}" || ok "Запрос очистки кэша выполнен"
  else
    info "trim-caches пропущен (opt-in: --trim-caches)"
  fi
  if [[ "$compile" -eq 1 ]]; then
    warn "cmd package compile -m speed-profile -a: операция может нагреть устройство и создать I/O-нагрузку."
    o="$(sh_exec 'cmd package compile -m speed-profile -a')"
    [[ "$o" == *"Error"* || "$o" == *"Unknown"* ]] && warn "compile: ${o:0:140}" || ok "Профильная компиляция запущена"
  else
    info "compile пропущен (opt-in: --compile)"
  fi
}
