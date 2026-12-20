#!/usr/bin/env bash
# Цвета, логи, диспетчер привилегий, санитайзинг, честный exit-code удалённой команды.
set -u

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  C_RED=$'\033[31m'; C_YEL=$'\033[33m'; C_GRN=$'\033[32m'
  C_CYN=$'\033[36m'; C_BOLD=$'\033[1m'; C_NC=$'\033[0m'
else
  C_RED=""; C_YEL=""; C_GRN=""; C_CYN=""; C_BOLD=""; C_NC=""
fi
log()  { printf '%s\n' "$*"; }
info() { printf '%s[·]%s %s\n' "$C_CYN" "$C_NC" "$*"; }
ok()   { printf '%s[✓]%s %s\n' "$C_GRN" "$C_NC" "$*"; }
warn() { printf '%s[!]%s %s\n' "$C_YEL" "$C_NC" "$*" >&2; }
err()  { printf '%s[✗]%s %s\n' "$C_RED" "$C_NC" "$*" >&2; }
die()  { err "$*"; exit 1; }
step() { printf '\n%s[%s] %s%s\n' "$C_BOLD" "$1" "$2" "$C_NC"; }
need_cmd() { command -v "$1" >/dev/null 2>&1 || die "Не найдена команда: $1"; }
strip_cr() { tr -d '\r'; }
adb_get_state() {
  if [[ -n "$ADB_SERIAL" ]]; then
    "$ADB_BIN" -s "$ADB_SERIAL" get-state 2>/dev/null | strip_cr
  else
    "$ADB_BIN" get-state 2>/dev/null | strip_cr
  fi
}

safe_token() { [[ "$1" =~ ^[A-Za-z0-9._:/@+=-]*$ ]] || { warn "Недопустимое значение '$1' — пропуск"; return 1; }; }
json_escape() { printf '%s' "$1" | tr -d '"\\\r\n' | cut -c1-120; }

MODE=""; RISH_BIN=""; ADB_BIN="adb"; ADB_SERIAL="${ADB_SERIAL:-}"

find_rish() {
  local c
  for c in "$(command -v rish 2>/dev/null)" "$HOME/rish" "$HOME/bin/rish" \
           "${PREFIX:-}/bin/rish" "$PWD/rish"; do
    [[ -n "$c" && -f "$c" ]] || continue
    [[ -x "$c" ]] || chmod +x "$c" 2>/dev/null || continue
    RISH_BIN="$c"; return 0
  done
  return 1
}
offer_rish() {
  warn "rish не найден. Официальный источник: https://github.com/RikkaApps/Shizuku/tree/master/rish"
  log "  pkg install curl   (или wget); затем RISH_URL='<прямая ссылка на rish>' ./optimize.sh apply"
  log "  curl -fL -o ~/rish \"\$RISH_URL\" && chmod +x ~/rish"
  if [[ -n "${RISH_URL:-}" ]]; then
    if command -v curl >/dev/null 2>&1; then
      curl -fL --retry 2 -o "$HOME/rish" "$RISH_URL" && chmod +x "$HOME/rish" && find_rish && return 0
    elif command -v wget >/dev/null 2>&1; then
      wget -O "$HOME/rish" "$RISH_URL" && chmod +x "$HOME/rish" && find_rish && return 0
    fi
    warn "Не удалось скачать rish по RISH_URL — продолжаем с другими режимами."
  fi
  return 1
}
rish_probe() {
  local o
  o="$("$RISH_BIN" -c 'id -u; whoami' </dev/null 2>&1 | strip_cr)"   # </dev/null + 2>&1 обязательны
  if [[ "$o" == *"not running"* || "$o" == *"denied"* ]]; then
    warn "Shizuku не запущен / доступ не выдан: ${o:0:160}"; return 1; fi
  [[ "$o" == *"shell"* || "$o" == *"root"* || "$o" =~ (^|[[:space:]])2000([[:space:]]|$) ]]
}

# Маркер __X14T_RC__: adb exec-out / su / rish не всегда пробрасывают код удалённой команды.
sh_exec_raw() {
  local full="$1; printf '\n__X14T_RC__%d' \$?"
  case "$MODE" in
    root)    su -c "$full" </dev/null 2>&1 ;;
    shizuku) "$RISH_BIN" -c "$full" </dev/null 2>&1 ;;
    adb)
      if [[ -n "$ADB_SERIAL" ]]; then "$ADB_BIN" -s "$ADB_SERIAL" exec-out "$full" </dev/null 2>&1
      else "$ADB_BIN" exec-out "$full" </dev/null 2>&1; fi ;;
    *) die "Режим привилегий не определён";;
  esac
}
sh_exec() {
  local raw rc o
  raw="$(sh_exec_raw "$1")"
  raw="${raw//\$'\r'/}"
  rc="$(printf '%s' "$raw" | sed -n 's/.*__X14T_RC__\([0-9]*\)$/\1/p')"
  o="$(printf '%s' "$raw" | sed 's/__X14T_RC__[0-9]*$//')"
  if [[ -z "$rc" ]]; then
    warn "Удалённая команда не вернула маркер exit-code: ${1:0:120}"
    rc=127
  fi
  printf '%s' "$o"
  return "$rc"
}

detect_mode() {
  local forced="${1:-}" st
  if [[ -n "$forced" ]]; then
    MODE="$forced"
    case "$MODE" in
      root)    command -v su >/dev/null 2>&1 || die "su недоступен" ;;
      shizuku) find_rish || offer_rish || die "rish недоступен"; rish_probe || die "Shizuku не отвечает" ;;
      adb)     need_cmd "$ADB_BIN"; [[ "$(adb_get_state)" == "device" ]] || die "adb get-state != device" ;;
      *) die "Неизвестный --mode: $MODE";; esac
    ok "Режим (принудительно): $MODE"; return
  fi
  if [[ -n "${TERMUX_VERSION:-}" || -d /data/data/com.termux ]]; then
    if find_rish && rish_probe; then MODE="shizuku"; ok "Режим: Termux + Shizuku (rish=$RISH_BIN)"; return; fi
    if ! find_rish; then offer_rish; fi
  fi
  if command -v su >/dev/null 2>&1; then
    if su -c 'id -u' </dev/null 2>&1 | strip_cr | grep -qx '0'; then
      MODE="root"; ok "Режим: root (su -c)"; return; fi
  fi
  if command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
    warn "sudo -n на хосте не даёт привилегий на устройстве — не используем."; fi
  if command -v adb >/dev/null 2>&1; then
    st="$(adb_get_state)"
    if [[ "$st" == "device" ]]; then MODE="adb"; ADB_BIN="adb"; ok "Режим: ADB (exec-out)"; return; fi
    warn "adb get-state = '$st' (ожидалось 'device')"
  fi
  if find_rish && rish_probe; then MODE="shizuku"; ok "Режим: Shizuku/rish"; return; fi
  die "Нет доступных привилегий. Включите USB-отладку / Shizuku / root."
}

device_prop() { sh_exec "getprop '$1'" | head -n 1; }

PACKAGES_CACHE=""
ensure_packages_cache() {
  [[ -n "$PACKAGES_CACHE" && -f "$PACKAGES_CACHE" ]] && return 0
  PACKAGES_CACHE="$(mktemp "${TMPDIR:-/tmp}/x14t-pkgs.XXXXXX")"
  sh_exec "pm list packages --user 0" | sed 's/^package://' | strip_cr | sort -u > "$PACKAGES_CACHE"
}
package_exists() { ensure_packages_cache; grep -qxF "$1" "$PACKAGES_CACHE"; }
