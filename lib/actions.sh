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

# package_probe: 0 = установлен, 1 = не установлен, 2 = не удалось прочитать список.
package_probe() {
  local pkg="$1" out
  if ! out="$(sh_exec 'pm list packages --user 0')"; then
    warn "Не удалось проверить наличие пакета $pkg"
    return 2
  fi
  printf '%s\n' "$out" | grep -qxF "package:$pkg"
}

# package_disabled_probe: 0 = отключён, 1 = не отключён, 2 = ошибка чтения.
package_disabled_probe() {
  local pkg="$1" out
  if ! out="$(sh_exec 'pm list packages -d --user 0')"; then
    warn "Не удалось проверить состояние пакета $pkg"
    return 2
  fi
  printf '%s\n' "$out" | grep -qxF "package:$pkg"
}

disable_user_package() {
  local pkg="$1" out probe_rc
  if ! out="$(sh_exec "pm disable-user --user 0 '$pkg'")"; then
    warn "disable-user $pkg завершился ошибкой: ${out:0:140}"
    return 1
  fi
  if [[ "$out" == *"Error:"* || "$out" == *"Unknown package"* ]]; then
    warn "disable-user $pkg: ${out:0:140}"
    return 1
  fi
  if package_disabled_probe "$pkg"; then
    printf 'disabled|%s\n' "$pkg" >> "$SNAP_DIR/state.tsv"
    ok "disabled-user подтверждён: $pkg"
    return 0
  else
    probe_rc=$?
    warn "disable-user $pkg не подтверждён чтением Package Manager (код проверки: $probe_rc)"
    return 1
  fi
}

debloat_one() { # → uninstalled|disabled|appops_only|partial|failed|skipped
  local pkg="$1" act="$2" out probe_rc appops_failed=0 appops_done=0
  safe_token "$pkg" || { warn "Имя пакета отклонено: $pkg"; echo skipped; return; }

  # Do not destroy a pre-existing user choice by later enabling the package on restore.
  package_disabled_probe "$pkg"
  probe_rc=$?
  if [[ "$probe_rc" -eq 0 ]]; then
    info "$pkg уже отключён до запуска; состояние сохраняется без изменений"
    echo skipped
    return
  elif [[ "$probe_rc" -ne 1 ]]; then
    warn "Не удалось прочитать состояние $pkg; пакет не изменяется"
    echo failed
    return
  fi

  if [[ "$act" == "disable_only" ]]; then
    if disable_user_package "$pkg"; then echo disabled; else echo failed; fi
    return
  fi

  if out="$(sh_exec "pm uninstall -k --user 0 '$pkg'")" &&
     [[ "$out" != *"Error:"* && "$out" != *"DELETE_FAILED"* ]]; then
    if package_probe "$pkg"; then
      warn "pm uninstall сообщил об успехе, но $pkg всё ещё установлен"
    else
      probe_rc=$?
      if [[ "$probe_rc" -eq 1 ]]; then
        printf 'uninstalled|%s\n' "$pkg" >> "$SNAP_DIR/state.tsv"
        ok "uninstall подтверждён Package Manager: $pkg"
        echo uninstalled
        return
      fi
      warn "Не удалось проверить результат uninstall для $pkg"
    fi
  else
    warn "uninstall $pkg → ${out:0:140}"
  fi

  info "fallback: pm disable-user --user 0 $pkg"
  if disable_user_package "$pkg"; then
    echo disabled
    return
  fi

  info "fallback 2: AppOps ignore для $pkg"
  if appops_apply "$pkg" RUN_IN_BACKGROUND ignore; then
    appops_done=1
  else
    appops_failed=1
  fi
  if appops_apply "$pkg" RUN_ANY_IN_BACKGROUND ignore; then
    appops_done=$((appops_done + 1))
  else
    appops_failed=1
  fi

  if [[ "$appops_failed" -eq 0 ]]; then
    echo appops_only
  elif [[ "$appops_done" -gt 0 ]]; then
    warn "Для $pkg применена только часть AppOps-ограничений; успешные операции сохранены для отката"
    echo partial
  else
    echo failed
  fi
}

restrict_background() {
  local line pkg act desc n=0 failed=0 probe_rc
  for line in "$@"; do
    IFS='|' read -r pkg act desc <<<"$line"
    [[ "$act" == "critical" ]] && continue
    is_critical "$pkg" && continue
    if package_probe "$pkg"; then
      if appops_apply "$pkg" RUN_IN_BACKGROUND ignore &&
         appops_apply "$pkg" RUN_ANY_IN_BACKGROUND ignore; then
        n=$((n + 1))
      else
        failed=$((failed + 1))
        warn "Не все AppOps-ограничения подтверждены для $pkg"
      fi
    else
      probe_rc=$?
      if [[ "$probe_rc" -eq 2 ]]; then failed=$((failed + 1)); fi
    fi
  done
  if [[ "$failed" -eq 0 ]]; then
    ok "AppOps-ограничения подтверждены для $n пакетов"
    return 0
  fi
  warn "AppOps: успешно $n пакетов, с ошибками $failed"
  return 1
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
  local dry="$1" dns="$2" compile="$3" overlay="$4" trim_caches="$5" mobile_data_always_on="${6:-0}" out errors=0
  [[ "$dry" -eq 1 ]] && {
    info "[dry] DNS=${dns:-без изменений}, анимации=0, disable_hw_overlay=${overlay}, trim-caches=${trim_caches}, mobile_data_always_on=$([[ "$mobile_data_always_on" -eq 1 ]] && printf off || printf unchanged)"
    return 0
  }
  safe_token "$dns" || { warn "DNS '$dns' отклонён, пропуск Private DNS"; dns=""; }

  if [[ -n "$dns" ]]; then
    # Не включаем hostname mode, если запись адреса DNS не подтверждена.
    if settings_apply global private_dns_specifier "$dns"; then
      settings_apply global private_dns_mode hostname || errors=$((errors + 1))
    else
      errors=$((errors + 1))
      warn "Private DNS mode не переключён: hostname сервера не удалось подтвердить."
    fi
  else
    info "Private DNS не меняется (передайте --dns=HOST для настройки)."
  fi

  for k in animator_duration_scale window_animation_scale transition_animation_scale; do
    settings_apply global "$k" 0 || errors=$((errors + 1))
  done

  if [[ "$mobile_data_always_on" -eq 1 ]]; then
    warn "mobile_data_always_on=0: переключение с Wi-Fi на мобильную сеть может стать медленнее."
    settings_apply global mobile_data_always_on 0 || errors=$((errors + 1))
  else
    info "mobile_data_always_on не меняется (opt-in: --disable-mobile-data-always-on)"
  fi

  if [[ "$overlay" -eq 1 ]]; then
    warn "disable_hw_overlay=1 включён вручную; эффект зависит от GPU/HWC и может увеличить расход."
    settings_apply global disable_hw_overlay 1 || errors=$((errors + 1))
  else
    info "disable_hw_overlay не трогаем (opt-in: --force-overlay-disable)"
  fi

  if [[ "$trim_caches" -eq 1 ]]; then
    warn "pm trim-caches удаляет пересоздаваемые кэши; возможны более медленные первые запуски приложений."
    if out="$(sh_exec 'pm trim-caches 999999999')" &&
       [[ "$out" != *"Error"* && "$out" != *"Unknown"* ]]; then
      ok "Запрос очистки кэша выполнен"
    else
      warn "trim-caches не подтверждён: ${out:0:140}"
      errors=$((errors + 1))
    fi
  else
    info "trim-caches пропущен (opt-in: --trim-caches)"
  fi

  if [[ "$compile" -eq 1 ]]; then
    warn "cmd package compile -m speed-profile -a: операция может нагреть устройство и создать I/O-нагрузку."
    if out="$(sh_exec 'cmd package compile -m speed-profile -a')" &&
       [[ "$out" != *"Error"* && "$out" != *"Unknown"* ]]; then
      ok "Запрос профильной компиляции выполнен"
    else
      warn "compile не подтверждён: ${out:0:140}"
      errors=$((errors + 1))
    fi
  else
    info "compile пропущен (opt-in: --compile)"
  fi

  if [[ "$errors" -eq 0 ]]; then
    return 0
  fi
  warn "Не удалось подтвердить применение $errors операций настройки"
  return 1
}
