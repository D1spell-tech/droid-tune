#!/usr/bin/env bash
# Разделитель ВЕЗДЕ '|' (не TAB): .cmd не умеет надёжно парсить литеральный TAB в for /f.
set -u
SNAP_DIR=""

settings_get() {
  local v; v="$(sh_exec "settings get $1 $2" | head -n 1)"; v="${v//$'\r'/}"
  [[ -z "$v" || "$v" == "null" || "$v" == *"Invalid setting"* ]] && v="__NULL__"
  printf '%s' "$v"
}
settings_save() {
  if awk -F'|' -v ns="$1" -v key="$2" '$1 == ns && $2 == key { found=1; exit } END { exit(found ? 0 : 1) }' "$SNAP_DIR/settings_before.txt"; then
    return 0
  fi
  printf '%s|%s|%s\n' "$1" "$2" "$(settings_get "$1" "$2")" >> "$SNAP_DIR/settings_before.txt"
}
settings_apply() {
  safe_token "$3" || return 1
  settings_save "$1" "$2"
  local o; o="$(sh_exec "settings put $1 '$2' '$3'")"
  if [[ "$o" == *"Error"* || "$o" == *"Invalid"* ]]; then
    warn "settings put $1 $2 не удалось: ${o:0:140}"; return 1; fi
  info "settings put $1 $2 = $3"; printf 'setting|%s|%s\n' "$1" "$2" >> "$SNAP_DIR/state.tsv"
}
settings_restore_one() {
  local ns="$1" key="$2" val="$3" o
  if [[ "$val" == "__NULL__" || -z "$val" ]]; then
    o="$(sh_exec "settings delete $ns '$key'")"
    [[ "$o" == *"Error"* || "$o" == *"Invalid"* ]] && sh_exec "settings put $ns '$key' ''" >/dev/null
    info "settings delete $ns $key"
  else
    safe_token "$val" || return 1
    sh_exec "settings put $ns '$key' '$val'" >/dev/null
    info "settings put $ns $key = $val (исходное)"
  fi
}

appops_get() {
  local o m
  o="$(sh_exec "appops get '$1' '$2'" | head -n 1)"
  m="$(printf '%s' "$o" | awk 'NR==1{for(i=1;i<=NF;i++){gsub(/[^a-z-]/,"",$i);
        if($i ~ /^(allow|ignore|deny|default|foreground|foreground-service)$/){print $i;exit}}}')"
  [[ -z "$m" ]] && m="__DEFAULT__"; printf '%s' "$m"
}
appops_save() {
  if awk -F'|' -v pkg="$1" -v op="$2" '$1 == pkg && $2 == op { found=1; exit } END { exit(found ? 0 : 1) }' "$SNAP_DIR/appops_before.txt"; then
    return 0
  fi
  printf '%s|%s|%s\n' "$1" "$2" "$(appops_get "$1" "$2")" >> "$SNAP_DIR/appops_before.txt"
}
appops_apply() {
  appops_save "$1" "$2"
  local o; o="$(sh_exec "appops set '$1' '$2' '$3'")"
  if [[ "$o" == *"Error"* || "$o" == *"No operations"* ]]; then warn "appops set $1 $2: ${o:0:120}"; return 1; fi
  printf 'appops|%s|%s\n' "$1" "$2" >> "$SNAP_DIR/state.tsv"
}
appops_restore_one() {
  local m="$3"; [[ "$m" == "__DEFAULT__" || -z "$m" ]] && m="default"
  sh_exec "appops set '$1' '$2' '$m'" >/dev/null
  info "appops set $1 $2 = $m (исходное)"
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
          sh_exec "pm install-existing --user 0 '$b'" >/dev/null || {
            warn "install-existing не сработал для $b (возможно, нужен pm enable)"; rc=1; }
          sh_exec "pm enable --user 0 '$b'" >/dev/null || true ;;
        disabled)
          info "pm enable --user 0 $b"
          sh_exec "pm enable --user 0 '$b'" >/dev/null || { warn "pm enable $b не удался"; rc=1; } ;;
      esac
    done < <(tr -d '\r' < "$d/state.tsv")
  fi
  info "Снятие ограничений appops (по исходным значениям)..."
  if [[ -f "$d/appops_before.txt" ]]; then
    while IFS='|' read -r a b c; do
      [[ -z "$a" ]] && continue; appops_restore_one "$a" "$b" "$c"
    done < <(tr -d '\r' < "$d/appops_before.txt")
  fi
  info "Возврат глобальных настроек..."
  if [[ -f "$d/settings_before.txt" ]]; then
    while IFS='|' read -r a b c; do
      [[ -z "$a" ]] && continue; settings_restore_one "$a" "$b" "$c"
    done < <(tr -d '\r' < "$d/settings_before.txt")
  fi
  # appops_before.txt contains the original value for each package/operation.
  # Do not reset appops to "default" from state.tsv: that would overwrite the snapshot.
  [[ "$rc" -eq 0 ]] && ok "Откат выполнен без ошибок" || warn "Откат выполнен с предупреждениями (см. лог выше)"
}
