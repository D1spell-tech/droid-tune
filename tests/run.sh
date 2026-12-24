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

sh_exec_raw() {
  printf 'simulated remote output\n'
  return 0
}
if sh_exec 'false' >/dev/null; then
  fail 'missing remote exit-code marker was reported as success'
fi
source "$ROOT/lib/common.sh"
pass 'missing remote exit-code marker fails closed'


registry_count=0
while IFS= read -r entry; do
  IFS='|' read -r package action description <<< "$entry"
  [[ "$package" =~ ^[A-Za-z0-9._]+$ ]] || fail "invalid package identifier: $package"
  [[ "$action" == "safe_to_remove" || "$action" == "disable_only" || "$action" == "critical" ]] || fail "invalid action: $action"
  [[ -n "$description" ]] || fail "empty description for $package"
  registry_count=$((registry_count + 1))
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
APPOPS_STATE="$TMP_DIR/appops.state"
SETTINGS_STATE="$TMP_DIR/settings.state"
MOBILE_DATA_STATE_FILE="$TMP_DIR/mobile-data-always-on.state"
PM_INSTALLED_FILE="$TMP_DIR/pm-installed.state"
PM_DISABLED_FILE="$TMP_DIR/pm-disabled.state"
printf 'RUN_IN_BACKGROUND: allow\n' > "$APPOPS_STATE"
printf '1.0\n' > "$SETTINGS_STATE"
printf '1\n' > "$MOBILE_DATA_STATE_FILE"
: > "$PM_INSTALLED_FILE"
printf 'package:com.example.disabled\n' > "$PM_DISABLED_FILE"
FAIL_COMMAND=""
IGNORE_SETTINGS_WRITE=0

sh_exec() {
  printf '%s\n' "$1" >> "$COMMAND_LOG"
  if [[ -n "$FAIL_COMMAND" && "$1" == "$FAIL_COMMAND" ]]; then
    printf 'Error: simulated command failure\n'
    return 1
  fi

  case "$1" in
    "appops get 'com.example.test' 'RUN_IN_BACKGROUND'"|\
    "appops get 'com.example.default' 'RUN_IN_BACKGROUND'")
      cat "$APPOPS_STATE"
      ;;
    "appops set 'com.example.test' 'RUN_IN_BACKGROUND' 'ignore'"|\
    "appops set 'com.example.default' 'RUN_IN_BACKGROUND' 'ignore'")
      printf 'RUN_IN_BACKGROUND: ignore\n' > "$APPOPS_STATE"
      ;;
    "appops set 'com.example.test' 'RUN_IN_BACKGROUND' 'allow'"|\
    "appops set 'com.example.default' 'RUN_IN_BACKGROUND' 'allow'")
      printf 'RUN_IN_BACKGROUND: allow\n' > "$APPOPS_STATE"
      ;;
    "appops set 'com.example.test' 'RUN_IN_BACKGROUND' 'default'"|\
    "appops set 'com.example.default' 'RUN_IN_BACKGROUND' 'default'")
      printf 'No operations.\nDefault mode: allow\n' > "$APPOPS_STATE"
      ;;
    "settings get global window_animation_scale")
      cat "$SETTINGS_STATE"
      ;;
    "settings get global mobile_data_always_on")
      cat "$MOBILE_DATA_STATE_FILE"
      ;;
    "settings put global 'mobile_data_always_on' '0'")
      printf '0\n' > "$MOBILE_DATA_STATE_FILE"
      ;;
    "settings put global 'mobile_data_always_on' '1'")
      printf '1\n' > "$MOBILE_DATA_STATE_FILE"
      ;;
    "settings put global 'window_animation_scale' '0'")
      [[ "$IGNORE_SETTINGS_WRITE" -eq 1 ]] || printf '0\n' > "$SETTINGS_STATE"
      ;;
    "settings put global 'window_animation_scale' '1.0'")
      printf '1.0\n' > "$SETTINGS_STATE"
      ;;
    "settings put global 'window_animation_scale' ''"|"settings delete global 'window_animation_scale'")
      printf 'null\n' > "$SETTINGS_STATE"
      ;;
    "pm list packages --user 0")
      cat "$PM_INSTALLED_FILE"
      ;;
    "pm list packages -d --user 0")
      cat "$PM_DISABLED_FILE"
      ;;
    "pm install-existing --user 0 'com.example.removed'")
      printf 'package:com.example.removed\n' >> "$PM_INSTALLED_FILE"
      printf 'Success\n'
      ;;
    "pm enable --user 0 'com.example.removed'")
      grep -vxF 'package:com.example.removed' "$PM_DISABLED_FILE" > "$TMP_DIR/disabled.next" || true
      mv "$TMP_DIR/disabled.next" "$PM_DISABLED_FILE"
      printf 'Default state changed\n'
      ;;
    "pm enable --user 0 'com.example.disabled'")
      grep -vxF 'package:com.example.disabled' "$PM_DISABLED_FILE" > "$TMP_DIR/disabled.next" || true
      mv "$TMP_DIR/disabled.next" "$PM_DISABLED_FILE"
      printf 'Default state changed\n'
      ;;
  esac
  return 0
}

# Existing user-disabled packages must remain disabled and must not enter this run's restore state.
disabled_result="$(debloat_one com.example.disabled disable_only)"
[[ "$(printf '%s\n' "$disabled_result" | tail -n 1)" == "skipped" ]] || fail "a package disabled before apply was modified"
if grep -Fq "pm disable-user --user 0 'com.example.disabled'" "$COMMAND_LOG"; then
  fail "a pre-disabled package was disabled again"
fi
if grep -Fq "disabled|com.example.disabled" "$SNAP_DIR/state.tsv"; then
  fail "a pre-disabled package was recorded for enabling on restore"
fi
pass "pre-existing disabled package state is preserved"

: > "$PM_DISABLED_FILE"

appops_save com.example.test RUN_IN_BACKGROUND
printf 'RUN_IN_BACKGROUND: ignore\n' > "$APPOPS_STATE"
appops_save com.example.test RUN_IN_BACKGROUND
saved_count="$(wc -l < "$SNAP_DIR/appops_before.txt" | tr -d ' ')"
[[ "$saved_count" == "1" ]] || fail "AppOps original state was recorded more than once"
[[ "$(cat "$SNAP_DIR/appops_before.txt")" == 'com.example.test|RUN_IN_BACKGROUND|allow' ]] || fail "AppOps snapshot did not preserve the first value"
pass "snapshot keeps the first AppOps value"

printf '1.0\n' > "$SETTINGS_STATE"
settings_save global window_animation_scale
printf '0.5\n' > "$SETTINGS_STATE"
settings_save global window_animation_scale
saved_count="$(wc -l < "$SNAP_DIR/settings_before.txt" | tr -d ' ')"
[[ "$saved_count" == "1" ]] || fail "settings original state was recorded more than once"
[[ "$(cat "$SNAP_DIR/settings_before.txt")" == 'global|window_animation_scale|1.0' ]] || fail "settings snapshot did not preserve the first value"
pass "snapshot keeps the first settings value"

printf 'RUN_IN_BACKGROUND: allow\n' > "$APPOPS_STATE"
appops_apply com.example.test RUN_IN_BACKGROUND ignore || fail "successful AppOps change was not verified"
[[ "$(cat "$APPOPS_STATE")" == 'RUN_IN_BACKGROUND: ignore' ]] || fail "AppOps mock did not reflect the applied mode"
grep -Fq 'appops|com.example.test|RUN_IN_BACKGROUND' "$SNAP_DIR/state.tsv" || fail "verified AppOps operation was not recorded"
pass "AppOps apply checks readback before recording success"

printf '1.0\n' > "$SETTINGS_STATE"
settings_apply global window_animation_scale 0 || fail "successful settings change was not verified"
[[ "$(cat "$SETTINGS_STATE")" == '0' ]] || fail "settings mock did not reflect the applied value"
grep -Fq 'setting|global|window_animation_scale' "$SNAP_DIR/state.tsv" || fail "verified setting was not recorded"
pass "settings apply checks readback before recording success"

printf '1\n' > "$MOBILE_DATA_STATE_FILE"
settings_apply global mobile_data_always_on 0 || fail "mobile_data_always_on change was not verified"
[[ "$(cat "$MOBILE_DATA_STATE_FILE")" == "0" ]] || fail "mobile_data_always_on mock did not reflect the applied value"
grep -Fq 'setting|global|mobile_data_always_on' "$SNAP_DIR/state.tsv" || fail "mobile_data_always_on setting was not recorded"
grep -Fq 'global|mobile_data_always_on|1' "$SNAP_DIR/settings_before.txt" || fail "mobile_data_always_on original value was not snapshotted"
pass "mobile_data_always_on uses the verified settings snapshot path"

before_dry_commands="$(wc -l < "$COMMAND_LOG" | tr -d ' ')"
dry_output="$(apply_tweaks 1 "" 0 0 0 1)"
grep -Fq "mobile_data_always_on=off" <<< "$dry_output" || fail "dry-run did not preview the mobile data option"
after_dry_commands="$(wc -l < "$COMMAND_LOG" | tr -d ' ')"
[[ "$before_dry_commands" == "$after_dry_commands" ]] || fail "dry-run unexpectedly executed a device command"
pass "mobile data option is visible in dry-run without device changes"

state_count="$(wc -l < "$SNAP_DIR/state.tsv" | tr -d ' ')"
FAIL_COMMAND="appops set 'com.example.test' 'RUN_IN_BACKGROUND' 'deny'"
if appops_apply com.example.test RUN_IN_BACKGROUND deny; then
  fail "AppOps setter failure was reported as success"
fi
FAIL_COMMAND=""
new_state_count="$(wc -l < "$SNAP_DIR/state.tsv" | tr -d ' ')"
[[ "$new_state_count" == "$state_count" ]] || fail "failed AppOps write was recorded as applied"

FAIL_COMMAND="settings put global 'window_animation_scale' '5'"
if settings_apply global window_animation_scale 5; then
  fail "settings setter failure was reported as success"
fi
FAIL_COMMAND=""
new_state_count="$(wc -l < "$SNAP_DIR/state.tsv" | tr -d ' ')"
[[ "$new_state_count" == "$state_count" ]] || fail "failed settings write was recorded as applied"
pass "failed writes are not recorded as applied"

IGNORE_SETTINGS_WRITE=1
if settings_apply global window_animation_scale 7; then
  fail "settings readback mismatch was reported as success"
fi
IGNORE_SETTINGS_WRITE=0
pass "settings readback mismatch is detected"

printf 'appops|com.example.test|RUN_IN_BACKGROUND\nsetting|global|window_animation_scale\n' > "$SNAP_DIR/state.tsv"
printf 'RUN_IN_BACKGROUND: ignore\n' > "$APPOPS_STATE"
printf '0\n' > "$SETTINGS_STATE"
do_restore "$SNAP_DIR" >/dev/null || fail "valid restore returned an error"
grep -Fq "appops set 'com.example.test' 'RUN_IN_BACKGROUND' 'allow'" "$COMMAND_LOG" || fail "restore did not use the recorded AppOps value"
if grep -Fq "appops set 'com.example.test' 'RUN_IN_BACKGROUND' default" "$COMMAND_LOG"; then
  fail "restore overwrote the recorded explicit AppOps value with default"
fi
grep -Fq "settings put global 'window_animation_scale' '1.0'" "$COMMAND_LOG" || fail "restore did not use the recorded settings value"
[[ "$(cat "$APPOPS_STATE")" == 'RUN_IN_BACKGROUND: allow' ]] || fail "AppOps restore readback did not match"
[[ "$(cat "$SETTINGS_STATE")" == '1.0' ]] || fail "settings restore readback did not match"
[[ "$(cat "$MOBILE_DATA_STATE_FILE")" == '1' ]] || fail "mobile_data_always_on restore readback did not match"
pass "restore replays and verifies recorded AppOps and settings values"

SNAP_DIR="$TMP_DIR/default-snapshot"
mkdir -p "$SNAP_DIR"
: > "$SNAP_DIR/appops_before.txt"
: > "$SNAP_DIR/settings_before.txt"
: > "$SNAP_DIR/state.tsv"
printf 'No operations.\nDefault mode: allow\n' > "$APPOPS_STATE"
appops_save com.example.default RUN_IN_BACKGROUND || fail "could not save default AppOps state"
[[ "$(cat "$SNAP_DIR/appops_before.txt")" == 'com.example.default|RUN_IN_BACKGROUND|__DEFAULT__' ]] ||
  fail "appops getter did not preserve absence of an explicit override"
appops_apply com.example.default RUN_IN_BACKGROUND ignore || fail "could not apply AppOps after default snapshot"
appops_restore_one com.example.default RUN_IN_BACKGROUND __DEFAULT__ || fail "could not restore default AppOps mode"
APPOPS_RESTORED="$(cat "$APPOPS_STATE")"
[[ "$APPOPS_RESTORED" == *"No operations."* && "$APPOPS_RESTORED" == *"Default mode: allow"* ]] ||
  fail "AppOps default mode was not restored"
pass "AppOps snapshot distinguishes explicit mode from platform default"

printf 'RUN_IN_BACKGROUND: ignore\n' > "$APPOPS_STATE"
FAIL_COMMAND="appops set 'com.example.default' 'RUN_IN_BACKGROUND' 'default'"
if do_restore "$SNAP_DIR" >/dev/null; then
  fail "restore failure was reported as success"
fi
FAIL_COMMAND=""
pass "restore propagates AppOps restoration failures"

SNAP_DIR="$TMP_DIR/package-snapshot"
mkdir -p "$SNAP_DIR"
: > "$SNAP_DIR/appops_before.txt"
: > "$SNAP_DIR/settings_before.txt"
printf 'uninstalled|com.example.removed\ndisabled|com.example.disabled\n' > "$SNAP_DIR/state.tsv"
printf 'package:com.example.disabled\n' > "$PM_INSTALLED_FILE"
printf 'package:com.example.disabled\n' > "$PM_DISABLED_FILE"
do_restore "$SNAP_DIR" >/dev/null || fail "package restore returned an error"
grep -qxF 'package:com.example.removed' "$PM_INSTALLED_FILE" || fail "uninstalled package was not reinstalled"
grep -qxF 'package:com.example.disabled' "$PM_INSTALLED_FILE" || fail "disabled package disappeared during restore"
[[ ! -s "$PM_DISABLED_FILE" ]] || fail "a restored package is still disabled"
pass "restore verifies that packages are installed and enabled"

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

bash "$ROOT/optimize.sh" --help >"$TMP_DIR/help.txt" || fail "CLI help smoke test failed"
grep -Fq -- "--disable-mobile-data-always-on" "$TMP_DIR/help.txt" || fail "new mobile-data option is missing from CLI help"
pass "CLI help exposes mobile data always-on option"

printf '\nAll offline tests passed.\n'
