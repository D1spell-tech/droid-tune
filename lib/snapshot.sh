#!/usr/bin/env bash
# Разделитель ВЕЗДЕ '|': .cmd не умеет надёжно парсить литеральный TAB в for /f.
set -u
SNAP_DIR=""

settings_get() {
  local v
  if ! v="$(sh_exec "settings get $1 $2")"; then
    warn "Не удалось прочитать settings $1 $2"
    return 1
  fi
  v="${v//$'\r'/}"
  v="${v%%$'\n'*}"
  [[ -z "$v" || "$v" == "null" ]] && v="__NULL__"
  [[ "$v" == *"Invalid setting"* || "$v" == *"Error:"* ]] && {
    warn "Ошибка чтения settings $1 $2: ${v:0:140}"
    return 1
  }
  printf '%s' "$v"
}

settings_save() {
  local current
  if awk -F'|' -v ns="$1" -v key="$2" '$1 == ns && $2 == key { found=1; exit } END { exit(found ? 0 : 1) }' "$SNAP_DIR/settings_before.txt"; then
    return 0
  fi
  current="$(settings_get "$1" "$2")" || return 1
  printf '%s|%s|%s\n' "$1" "$2" "$current" >> "$SNAP_DIR/settings_before.txt"
}

settings_apply() {
  local o actual
  safe_token "$1" && safe_token "$2" && safe_token "$3" || return 1
  settings_save "$1" "$2" || {
    warn "Не меняю settings $1 $2: исходное значение не удалось сохранить"
    return 1
  }
  if ! o="$(sh_exec "settings put $1 '$2' '$3'")"; then
    warn "settings put $1 $2 завершился ошибкой: ${o:0:140}"
    return 1
  fi
  if [[ "$o" == *"Error:"* || "$o" == *"Invalid"* ]]; then
    warn "settings put $1 $2 не удалось: ${o:0:140}"
    return 1
  fi
  actual="$(settings_get "$1" "$2")" || return 1
  if [[ "$actual" != "$3" ]]; then
    warn "settings $1 $2: ожидалось '$3', прочитано '$actual'"
    return 1
  fi
  printf 'setting|%s|%s\n' "$1" "$2" >> "$SNAP_DIR/state.tsv"
  info "settings $1 $2 подтверждён: $actual"
}

settings_restore_one() {
  local ns="$1" key="$2" val="$3" o actual
  if [[ "$val" == "__NULL__" || -z "$val" ]]; then
    if ! o="$(sh_exec "settings delete $ns '$key'")"; then
      warn "settings delete $ns $key завершился ошибкой: ${o:0:140}; пробую пустое значение"
    fi
    actual="$(settings_get "$ns" "$key")" || return 1
    if [[ "$actual" != "__NULL__" ]]; then
      if ! o="$(sh_exec "settings put $ns '$key' ''")"; then
        warn "Не удалось вернуть пустое значение settings $ns $key: ${o:0:140}"
        return 1
      fi
      actual="$(settings_get "$ns" "$key")" || return 1
    fi
    if [[ "$actual" != "__NULL__" ]]; then
      warn "Откат settings $ns $key не подтверждён: '$actual' вместо null"
      return 1
    fi
  else
    safe_token "$val" || return 1
    if ! o="$(sh_exec "settings put $ns '$key' '$val'")"; then
      warn "Не удалось восстановить settings $ns $key: ${o:0:140}"
      return 1
    fi
    actual="$(settings_get "$ns" "$key")" || return 1
    if [[ "$actual" != "$val" ]]; then
      warn "Откат settings $ns $key не подтверждён: '$actual' вместо '$val'"
      return 1
    fi
  fi
  info "settings $ns $key восстановлен и проверен"
}

# Возвращает заданный режим для явной записи AppOps либо __DEFAULT__,
# если для операции нет override (даже если Default mode: allow показан отдельно).
appops_get() {
  local o line mode
  if ! o="$(sh_exec "appops get '$1' '$2'")"; then
    warn "Не удалось прочитать AppOps $1 $2: ${o:0:140}"
    return 1
  fi
  if [[ "$o" == *"Error:"* || "$o" == *"Unknown operation"* || "$o" == *"Can't find"* ]]; then
    warn "Ошибка чтения AppOps $1 $2: ${o:0:140}"
    return 1
  fi
  line="$(printf '%s\n' "$o" | awk -v op="$2" '
    {
      key=$1
      sub(/:$/, "", key)
      if (key == op) {
        value=$2
        sub(/;.*/, "", value)
        print value
        exit
      }
    }')"
  if [[ -z "$line" ]]; then
    printf '%s' "__DEFAULT__"
    return 0
  fi
  mode="$line"
  case "$mode" in
    allow|ignore|deny|default|foreground|foreground-service|errored)
      printf '%s' "$mode"
      ;;
    *)
      warn "Неизвестный режим AppOps для $1 $2: '$mode'"
      return 1
      ;;
  esac
}

appops_save() {
  local current
  if awk -F'|' -v pkg="$1" -v op="$2" '$1 == pkg && $2 == op { found=1; exit } END { exit(found ? 0 : 1) }' "$SNAP_DIR/appops_before.txt"; then
    return 0
  fi
  current="$(appops_get "$1" "$2")" || return 1
  printf '%s|%s|%s\n' "$1" "$2" "$current" >> "$SNAP_DIR/appops_before.txt"
}

appops_apply() {
  local o actual
  safe_token "$1" && safe_token "$2" && safe_token "$3" || return 1
  appops_save "$1" "$2" || {
    warn "Не меняю AppOps $1 $2: исходный режим не удалось сохранить"
    return 1
  }
  if ! o="$(sh_exec "appops set '$1' '$2' '$3'")"; then
    warn "appops set $1 $2 завершился ошибкой: ${o:0:140}"
    return 1
  fi
  if [[ "$o" == *"Error:"* || "$o" == *"Unknown operation"* ]]; then
    warn "appops set $1 $2: ${o:0:140}"
    return 1
  fi
  actual="$(appops_get "$1" "$2")" || return 1
  if [[ "$actual" != "$3" ]]; then
    warn "AppOps $1 $2: ожидалось '$3', прочитано '$actual'"
    return 1
  fi
  printf 'appops|%s|%s\n' "$1" "$2" >> "$SNAP_DIR/state.tsv"
  info "AppOps $1 $2 подтверждён: $actual"
}

package_verify_enabled() {
  local pkg="$1" rc
  package_probe "$pkg"
  rc=$?
  if [[ "$rc" -ne 0 ]]; then
    warn "Пакет $pkg не подтверждён как установленный после отката (код проверки: $rc)"
    return 1
  fi
  package_disabled_probe "$pkg"
  rc=$?
  if [[ "$rc" -eq 0 ]]; then
    warn "Пакет $pkg всё ещё отключён после отката"
    return 1
  fi
  if [[ "$rc" -ne 1 ]]; then
    warn "Не удалось проверить enabled-состояние $pkg (код проверки: $rc)"
    return 1
  fi
  info "Пакет $pkg установлен и включён"
}

appops_restore_one() {
  local expected="$3" target actual o
  target="$expected"
  [[ "$target" == "__DEFAULT__" || -z "$target" ]] && target="default"
  if ! o="$(sh_exec "appops set '$1' '$2' '$target'")"; then
    warn "Не удалось восстановить AppOps $1 $2: ${o:0:140}"
    return 1
  fi
  actual="$(appops_get "$1" "$2")" || return 1
  if [[ "$expected" == "__DEFAULT__" ]]; then
    [[ "$actual" == "__DEFAULT__" ]] || {
      warn "Откат AppOps $1 $2 не подтверждён: ожидался default, прочитано '$actual'"
      return 1
    }
  else
    [[ "$actual" == "$expected" ]] || {
      warn "Откат AppOps $1 $2 не подтверждён: ожидалось '$expected', прочитано '$actual'"
      return 1
    }
  fi
  info "AppOps $1 $2 восстановлен и проверен: $target"
}

snapshot_create() {
  local root="$1" diag="$2" ts base suffix=0
  ts="$(date +%Y%m%d-%H%M%S)"
  base="$ts"
  while [[ -e "$root/snapshots/$ts" ]]; do
    suffix=$((suffix + 1))
    ts="$base-$suffix"
  done
  SNAP_DIR="$root/snapshots/$ts"; mkdir "$SNAP_DIR" || die "Не удалось создать $SNAP_DIR"
  cp "$diag/packages_before.txt" "$SNAP_DIR/packages_before.txt" 2>/dev/null || true
  cp "$diag/props.txt" "$SNAP_DIR/props.txt" 2>/dev/null || true
  : > "$SNAP_DIR/state.tsv"; : > "$SNAP_DIR/settings_before.txt"; : > "$SNAP_DIR/appops_before.txt"
  {
    printf '{\n'
    printf '  "timestamp": "%s",\n' "$ts"
    printf '  "model": "%s",\n'      "$(json_escape "$(device_prop ro.product.model)")"
    printf '  "marketname": "%s",\n' "$(json_escape "$(device_prop ro.product.marketname)")"
    printf '  "android": "%s",\n'    "$(json_escape "$(device_prop ro.build.version.release)")"
    printf '  "hyperos": "%s",\n'    "$(json_escape "$(device_prop ro.mi.os.version.name)")"
    printf '  "build_id": "%s",\n'   "$(json_escape "$(device_prop ro.build.id)")"
    printf '  "privilege_mode": "%s",\n' "$MODE"
    printf '  "registry": "registry/xiaomi14t_hyperos3.json",\n'
    printf '  "reversible": true\n}\n'
  } > "$SNAP_DIR/meta.json"
  printf '%s\n' "$SNAP_DIR"
}

do_restore() {
  local d="$1" a b c rc=0
  SNAP_DIR="$d"
  info "Восстановление пакетов..."
  if [[ -f "$d/state.tsv" ]]; then
    while IFS='|' read -r a b c; do
      [[ -z "$a" ]] && continue
      case "$a" in
        uninstalled)
          info "pm install-existing --user 0 $b"
          if ! sh_exec "pm install-existing --user 0 '$b'" >/dev/null; then
            warn "install-existing не сработал для $b"; rc=1
          fi
          if ! sh_exec "pm enable --user 0 '$b'" >/dev/null; then
            warn "pm enable $b не удался"; rc=1
          fi
          package_verify_enabled "$b" || rc=1
          ;;
        disabled)
          info "pm enable --user 0 $b"
          if ! sh_exec "pm enable --user 0 '$b'" >/dev/null; then
            warn "pm enable $b не удался"; rc=1
          fi
          package_verify_enabled "$b" || rc=1
          ;;
      esac
    done < <(tr -d '\r' < "$d/state.tsv")
  fi
  info "Восстановление исходных AppOps..."
  if [[ -f "$d/appops_before.txt" ]]; then
    while IFS='|' read -r a b c; do
      [[ -z "$a" ]] && continue
      appops_restore_one "$a" "$b" "$c" || rc=1
    done < <(tr -d '\r' < "$d/appops_before.txt")
  fi
  info "Возврат глобальных настроек..."
  if [[ -f "$d/settings_before.txt" ]]; then
    while IFS='|' read -r a b c; do
      [[ -z "$a" ]] && continue
      settings_restore_one "$a" "$b" "$c" || rc=1
    done < <(tr -d '\r' < "$d/settings_before.txt")
  fi
  if [[ "$rc" -eq 0 ]]; then
    ok "Откат выполнен; значения AppOps и settings проверены"
    return 0
  fi
  warn "Откат завершился с ошибками. Проверьте предупреждения и повторите восстановление после устранения причины."
  return 1
}
