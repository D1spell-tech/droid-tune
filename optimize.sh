#!/usr/bin/env bash
# Droid Tune — обратимая оптимизация Android (ADB | Shizuku | Root)
# ./optimize.sh [diagnose|apply|restore <dir>] [флаги]
set -u   # НЕ set -e: ошибки pm/appops логируем и продолжаем

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
for f in common diagnostics snapshot actions assessment; do
  [[ -r "$ROOT/lib/$f.sh" ]] || { echo "Отсутствует lib/$f.sh" >&2; exit 1; }
  # shellcheck source=/dev/null
  source "$ROOT/lib/$f.sh"
done

REGISTRY="$ROOT/registry/packages.tsv"
DIAG="$ROOT/diagnostics"
ACTION="diagnose"; RESTORE_DIR=""; DRY_RUN=0; COMPILE=0; FORCE_OVERLAY_DISABLE=0; TRIM_CACHES=0; ALLOW_UNSUPPORTED_DEVICE=0; DISABLE_MOBILE_DATA_ALWAYS_ON=0
PRIVATE_DNS="${PRIVATE_DNS:-}"

usage() { cat <<'EOF'
Использование: ./optimize.sh <команда> [опции]
  diagnose                   только чтение (по умолчанию) + рекомендации
  apply                      снимок → debloat → appops → tweaks → сводка
  restore <snapshots/...>    полный откат по снимку
Опции:
  --dry-run                  показать действия, ничего не менять
  --mode=adb|shizuku|root    принудительный режим
  --serial=XXX               ADB_SERIAL для adb -s
  --dns=HOST                 задать Private DNS (по умолчанию не меняется)
  --disable-mobile-data-always-on не удерживать мобильную сеть активной при Wi-Fi
  --allow-unsupported-device разрешить apply на непроверенной модели
  --compile                  cmd package compile -m speed-profile -a
  --force-overlay-disable    settings put global disable_hw_overlay 1
  --trim-caches              очистить пересоздаваемые кэши (необязательно)
  -h, --help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    diagnose|apply) ACTION="$1"; shift ;;
    restore) ACTION="restore"; RESTORE_DIR="${2:-}"; shift 2 || shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    --compile) COMPILE=1; shift ;;
    --force-overlay-disable) FORCE_OVERLAY_DISABLE=1; shift ;;
    --trim-caches) TRIM_CACHES=1; shift ;;
    --disable-mobile-data-always-on) DISABLE_MOBILE_DATA_ALWAYS_ON=1; shift ;;
    --allow-unsupported-device) ALLOW_UNSUPPORTED_DEVICE=1; shift ;;
    --mode=*) FORCE_MODE="${1#*=}"; shift ;;
    --serial=*) ADB_SERIAL="${1#*=}"; shift ;;
    --dns=*) PRIVATE_DNS="${1#*=}"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "Неизвестный аргумент: $1 (см. -h)" ;;
  esac
done

log "════════════════════════════════════════════════════════════════"
log " Droid Tune · reversible Android optimizer"
log "════════════════════════════════════════════════════════════════"
warn "Перед запуском сделайте резервную копию данных. Автор не несёт ответственности за возможные последствия."
log "Никаких fastboot/flash/разделов/загрузчика. Только pm, appops, settings, cmd package."

detect_mode "${FORCE_MODE:-}"
[[ "$DRY_RUN" -eq 1 ]] && warn "DRY-RUN: изменения не применяются"
mkdir -p "$DIAG" "$ROOT/snapshots"

step "1/6" "Диагностика (read-only)..."
run_diagnostics "$DIAG" "$REGISTRY"

if [[ "$ACTION" == "diagnose" ]]; then
  ok "Диагностика завершена. Изменений не вносилось."
  log "Отчёт: $DIAG/ · Для применения: ./optimize.sh apply"; exit 0
fi

if [[ "$ACTION" == "restore" ]]; then
  [[ -n "$RESTORE_DIR" ]] || die "Укажите каталог: ./optimize.sh restore snapshots/2026....-......"
  [[ -d "$RESTORE_DIR" ]] || die "Каталог не найден: $RESTORE_DIR"
  step "2/6" "Откат из $RESTORE_DIR..."
  do_restore "$RESTORE_DIR" || exit 1
  step "6/6" "Готово"; ok "Откат завершён. Рекомендуется перезагрузка."
  log "Проверьте: звонки, SMS, Bluetooth, Wi-Fi, камера, уведомления."; exit 0
fi

if [[ "$ACTION" == "apply" && "$DRY_RUN" -eq 0 && "$ALLOW_UNSUPPORTED_DEVICE" -eq 0 ]]; then
  DEVICE_BRAND="$(grep '^brand=' "$DIAG/props.txt" | cut -d= -f2- | tr '[:upper:]' '[:lower:]')"
  DEVICE_MODEL="$(grep '^model=' "$DIAG/props.txt" | cut -d= -f2-)"
  DEVICE_MARKET="$(grep '^marketname=' "$DIAG/props.txt" | cut -d= -f2-)"
  DEVICE_CODENAME="$(grep '^device=' "$DIAG/props.txt" | cut -d= -f2-)"
  HYPEROS_VERSION="$(grep '^hyperos_name=' "$DIAG/props.txt" | cut -d= -f2-)"
  FIRMWARE_ORIGIN="$(grep '^firmware_origin=' "$DIAG/props.txt" | cut -d= -f2-)"
  ANDROID_VERSION="$(grep '^android=' "$DIAG/props.txt" | cut -d= -f2-)"
  DEVICE_MODEL_MATCH=0
  [[ "$DEVICE_MODEL" == *"14T"* || "$DEVICE_MARKET" == *"14T"* ]] && DEVICE_MODEL_MATCH=1
  if [[ "$DEVICE_BRAND" != "xiaomi" || "$DEVICE_MODEL_MATCH" -ne 1 ||
        "$DEVICE_CODENAME" != "degas" || "$ANDROID_VERSION" != "16" ||
        "$FIRMWARE_ORIGIN" != "official_markers" || "$HYPEROS_VERSION" != OS3* ]]; then
    die "Профиль пакетов рассчитан на Xiaomi 14T (degas) / прошивку с признаками официальной HyperOS 3 / Android 16. Для другого устройства используйте --allow-unsupported-device только после проверки реестра."
  fi
fi
[[ "$ALLOW_UNSUPPORTED_DEVICE" -eq 1 ]] && warn "ВНИМАНИЕ: применяем профиль на непроверенном устройстве по явному запросу."

step "2/6" "Снимок исходного состояния..."
SNAP_DIR="$(snapshot_create "$ROOT" "$DIAG")"; ok "Снимок: $SNAP_DIR"

step "3/6" "Debloat (обратимый)..."
mapfile -t REG < <(load_registry "$REGISTRY")
CNT_UN=0; CNT_DIS=0; CNT_SKIP=0; APPLY_ERRORS=0
for line in "${REG[@]}"; do
  IFS='|' read -r pkg act desc <<<"$line"
  if is_critical "$pkg"; then warn "Защищено (critical): $pkg — пропуск"; CNT_SKIP=$((CNT_SKIP + 1)); continue; fi
  if ! package_exists "$pkg"; then info "$pkg — не установлен, пропуск"; CNT_SKIP=$((CNT_SKIP + 1)); continue; fi
  [[ "$DRY_RUN" -eq 1 ]] && { info "[dry] $act $pkg ($desc)"; continue; }
  case "$(debloat_one "$pkg" "$act")" in
    uninstalled) CNT_UN=$((CNT_UN + 1)) ;;
    disabled|appops_only) CNT_DIS=$((CNT_DIS + 1)) ;;
    partial|failed)
      CNT_SKIP=$((CNT_SKIP + 1))
      APPLY_ERRORS=$((APPLY_ERRORS + 1))
      ;;
    *) CNT_SKIP=$((CNT_SKIP + 1)) ;;
  esac
done
ok "Удалено: $CNT_UN · отключено/ограничено: $CNT_DIS · пропущено: $CNT_SKIP"

step "4/6" "Ограничение фоновой активности..."
if [[ "$DRY_RUN" -eq 0 ]]; then
  restrict_background "${REG[@]}" || APPLY_ERRORS=$((APPLY_ERRORS + 1))
fi
freezer_probe_and_apply

step "5/6" "DNS / анимации / опциональная очистка кэша..."
apply_tweaks "$DRY_RUN" "$PRIVATE_DNS" "$COMPILE" "$FORCE_OVERLAY_DISABLE" "$TRIM_CACHES" "$DISABLE_MOBILE_DATA_ALWAYS_ON" ||
  APPLY_ERRORS=$((APPLY_ERRORS + 1))

step "6/6" "Сводка"
log "Режим привилегий        : $MODE"
log "Удалено                 : $CNT_UN"
log "Отключено               : $CNT_DIS"
log "Пропущено               : $CNT_SKIP"
log "Подтверждено settings   : $(grep -c '^setting|' "$SNAP_DIR/state.tsv" || true)"
log "Подтверждено AppOps     : $(grep -c '^appops|' "$SNAP_DIR/state.tsv" || true)"
log "Ошибок/неподтверждений  : $APPLY_ERRORS"
log "DNS                     : ${PRIVATE_DNS:-без изменений}"
ok "Снимок: $SNAP_DIR"
log "${C_BOLD}Команда отката:${C_NC}"
log "  ./optimize.sh restore $SNAP_DIR"
warn "Рекомендуется перезагрузка и проверка: звонки, SMS, Bluetooth, Wi-Fi, камера, уведомления."

if [[ "$APPLY_ERRORS" -gt 0 ]]; then
  warn "Применение завершилось частично: $APPLY_ERRORS операций не подтверждены. Используйте снимок для отката или проверьте ошибки выше."
  exit 1
fi
