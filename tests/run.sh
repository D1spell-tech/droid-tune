#!/usr/bin/env bash
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=/dev/null
source "$ROOT/lib/common.sh"
# shellcheck source=/dev/null
source "$ROOT/lib/actions.sh"
# shellcheck source=/dev/null
source "$ROOT/lib/snapshot.sh"
# shellcheck source=/dev/null
source "$ROOT/lib/assessment.sh"

fail() {
  printf '[FAIL] %s\n' "$1" >&2
  exit 1
}
pass() {
  printf '[PASS] %s\n' "$1"
}

is_critical com.xiaomi.joyose || fail "critical guard must protect Joyose"
is_critical com.google.android.gms || fail "critical guard must protect Google Play Services"
if is_critical com.example.unrelated; then
  fail "critical guard must not match an unrelated package"
fi
pass "critical-package guard"

safe_token com.example.valid || fail "valid package token rejected"
if safe_token 'bad;token' 2>/dev/null; then
  fail "unsafe token accepted"
fi
pass "token validation"

registry_count=0
while IFS= read -r entry; do
  IFS='|' read -r package action description <<< "$entry"
  [[ "$package" =~ ^[A-Za-z0-9._]+$ ]] || fail "invalid package identifier: $package"
  [[ "$action" == "safe_to_remove" || "$action" == "disable_only" || "$action" == "critical" ]] || fail "invalid action: $action"
  [[ -n "$description" ]] || fail "empty description for $package"
  ((registry_count++))
done < <(load_registry "$ROOT/registry/packages.tsv")
(( registry_count > 0 )) || fail "package registry is empty"
pass "TSV registry structure"

if command -v jq >/dev/null 2>&1; then
  while IFS= read -r item; do
    package="$(jq -r '.pkg' <<< "$item")"
    action="$(jq -r '.action' <<< "$item")"
    awk -F'|' -v package="$package" -v action="$action" \
      '$1 == package && $2 == action { found=1 } END { exit(found ? 0 : 1) }' \
      "$ROOT/registry/packages.tsv" || fail "JSON metadata entry is missing or differs in TSV: $package"
  done < <(jq -c '.packages[]' "$ROOT/registry/xiaomi14t_hyperos3.json")
  pass "JSON metadata entries are represented in TSV"
else
  printf '[SKIP] jq not installed; JSON / TSV parity check skipped\n'
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
mkdir -p "$TMP_DIR/snapshots" "$TMP_DIR/diagnostics"
MODE="unit-test"
device_prop() {
  printf 'test-device\n'
}

first_snapshot="$(snapshot_create "$TMP_DIR" "$TMP_DIR/diagnostics")"
second_snapshot="$(snapshot_create "$TMP_DIR" "$TMP_DIR/diagnostics")"
[[ "$first_snapshot" != "$second_snapshot" ]] || fail "snapshot directory collision was not avoided"
[[ -d "$first_snapshot" && -d "$second_snapshot" ]] || fail "snapshot directories were not created"
pass "snapshot names do not collide"

SNAP_DIR="$TMP_DIR/snapshot"
mkdir -p "$SNAP_DIR"
: > "$SNAP_DIR/appops_before.txt"
: > "$SNAP_DIR/settings_before.txt"
: > "$SNAP_DIR/state.tsv"
COMMAND_LOG="$TMP_DIR/commands.log"
APPOPS_RESPONSE='RUN_IN_BACKGROUND: allow'
SETTINGS_RESPONSE='1.0'

sh_exec() {
  printf '%s\n' "$1" >> "$COMMAND_LOG"
  case "$1" in
    "appops get 'com.example.test' 'RUN_IN_BACKGROUND'")
      printf '%s\n' "$APPOPS_RESPONSE"
      ;;
    "settings get global window_animation_scale")
      printf '%s\n' "$SETTINGS_RESPONSE"
      ;;
  esac
  return 0
}

appops_save com.example.test RUN_IN_BACKGROUND
APPOPS_RESPONSE='RUN_IN_BACKGROUND: ignore'
appops_save com.example.test RUN_IN_BACKGROUND
saved_count="$(wc -l < "$SNAP_DIR/appops_before.txt" | tr -d ' ')"
[[ "$saved_count" == "1" ]] || fail "AppOps original state was recorded more than once"
[[ "$(cat "$SNAP_DIR/appops_before.txt")" == 'com.example.test|RUN_IN_BACKGROUND|allow' ]] || fail "AppOps snapshot did not preserve the first value"
pass "snapshot keeps the first AppOps value"

settings_save global window_animation_scale
SETTINGS_RESPONSE='0.5'
settings_save global window_animation_scale
saved_count="$(wc -l < "$SNAP_DIR/settings_before.txt" | tr -d ' ')"
[[ "$saved_count" == "1" ]] || fail "settings original state was recorded more than once"
[[ "$(cat "$SNAP_DIR/settings_before.txt")" == 'global|window_animation_scale|1.0' ]] || fail "settings snapshot did not preserve the first value"
pass "snapshot keeps the first settings value"

printf 'appops|com.example.test|RUN_IN_BACKGROUND\nsetting|global|window_animation_scale\n' > "$SNAP_DIR/state.tsv"
do_restore "$SNAP_DIR" >/dev/null
grep -Fq "appops set 'com.example.test' 'RUN_IN_BACKGROUND' 'allow'" "$COMMAND_LOG" || fail "restore did not use the recorded AppOps value"
if grep -Fq "appops set 'com.example.test' 'RUN_IN_BACKGROUND' default" "$COMMAND_LOG"; then
  fail "restore overwrote the recorded AppOps value with default"
fi
grep -Fq "settings put global 'window_animation_scale' '1.0'" "$COMMAND_LOG" || fail "restore did not use the recorded settings value"
pass "restore uses recorded AppOps and settings values"

FIXTURE="$TMP_DIR/assessment-full"
mkdir -p "$FIXTURE"
cat > "$FIXTURE/battery.txt" <<'EOF'
level: 100
temperature: 320
health: 2
status: 5
EOF
cat > "$FIXTURE/battery_sysfs.txt" <<'EOF'
cycle_count=120
charge_full=5000000
charge_full_design=5000000
EOF
cat > "$FIXTURE/thermalservice.txt" <<'EOF'
Current thermal status: 0
EOF
printf 'thermal_zone0|cpu-therm|40000\nthermal_zone1|battery|32000\n' > "$FIXTURE/thermal_zones.txt"
printf 'MemTotal: 1048576 kB\nMemAvailable: 524288 kB\n' > "$FIXTURE/meminfo.txt"
printf 'some avg10=0.00 avg60=0.00 avg300=0.00 total=0\nfull avg10=0.00 avg60=0.00 avg300=0.00 total=0\n' > "$FIXTURE/pressure_memory.txt"
printf '0.20 0.30 0.25 1/100 2000\ncores=8\n' > "$FIXTURE/cpu_summary.txt"
printf 'Filesystem 1K-blocks Used Available Use%% Mounted on\n/dev/block/dm-0 1000000 500000 500000 50%% /data\n' > "$FIXTURE/storage.txt"
write_system_assessment "$FIXTURE" >/dev/null
grep -Fq 'Overall condition score: 100/100' "$FIXTURE/assessment.txt" || fail "healthy fixture assessment score mismatch"
grep -Fq 'Data coverage: 100/100 weighted points' "$FIXTURE/assessment.txt" || fail "full assessment coverage mismatch"
grep -Fq 'Observations: 1' "$FIXTURE/history_summary.txt" || fail "first history snapshot was not recorded"
pass "system assessment scores a complete healthy fixture and records history"

FIXTURE_MISSING="$TMP_DIR/assessment-partial"
mkdir -p "$FIXTURE_MISSING"
printf 'Filesystem 1K-blocks Used Available Use%% Mounted on\n/dev/block/dm-0 1000000 500000 500000 50%% /data\n' > "$FIXTURE_MISSING/storage.txt"
write_system_assessment "$FIXTURE_MISSING" >/dev/null
grep -Fq 'Overall condition score: 100/100' "$FIXTURE_MISSING/assessment.txt" || fail "single available metric should not be fabricated as a failure"
grep -Fq 'Data coverage: 20/100 weighted points' "$FIXTURE_MISSING/assessment.txt" || fail "missing metrics were incorrectly included in score coverage"
grep -Fq 'Confidence: LOW' "$FIXTURE_MISSING/assessment.txt" || fail "partial score confidence should be low"
grep -Fq 'Observations: 1' "$FIXTURE_MISSING/history_summary.txt" || fail "partial history snapshot was not recorded"
pass "assessment excludes missing metrics and reports low confidence"

bash "$ROOT/optimize.sh" --help >/dev/null || fail "CLI help smoke test failed"
pass "CLI help smoke test"

printf '\nAll offline tests passed.\n'
