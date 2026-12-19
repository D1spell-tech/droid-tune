# x14t-tune

Обратимая оптимизация **HyperOS 3 / Android 16** (тестовая цель — Xiaomi 14T corot).
Совместимо с Xiaomi/Redmi/POCO и другими устройствами на HyperOS 3; для не-14T используется универсальный безопасный профиль.
**Не делает** fastboot/flash/разблокировку/изменение разделов.

## Структура
    optimize.sh · lib/*.sh · registry/{xiaomi14t_hyperos3.json,packages.tsv}
    windows/optimize.cmd · snapshots/ · diagnostics/

`packages.tsv` — единственный runtime-источник (Termux без jq, CMD без JSON-парсера).
JSON — метаданные/описания. При добавлении пакета правьте ОБА файла.

## Termux + Shizuku (рекомендуется)
    pkg update && pkg install -y bash curl
    # Включить USB-отладку + «Отладка по Wi-Fi», запустить Shizuku, выдать Termux доступ
    # rish ищется в PATH, ~/rish, ~/bin/rish, $PREFIX/bin/rish
    # Если не найден: RISH_URL='<прямая ссылка на rish из github.com/RikkaApps/Shizuku/tree/master/rish>' ./optimize.sh apply
    chmod +x optimize.sh
    ./optimize.sh diagnose
    ./optimize.sh apply
    ./optimize.sh restore snapshots/20260101-120000

`rish` вызывается как `rish -c "<cmd>" </dev/null 2>&1` (иначе висит в интерактиве, ошибки в stderr).

## Root
`su -c` детектится автоматически (`id -u` = 0). `sudo` на хосте не используется для устройства.

## Linux / macOS (ADB)
`adb` в PATH, `adb get-state` = `device`, подтвердите RSA-отпечаток на телефоне.
    ./optimize.sh apply --serial=XXXX --dns=dns.adguard-dns.com

## Windows ADB
`platform-tools\adb.exe` в PATH, UTF-8 **без BOM** для .cmd, `chcp 65001` внутри.
    windows\optimize.cmd diagnose
    windows\optimize.cmd apply
    windows\optimize.cmd restore snapshots\20260101-120000
Опции: `--dry-run`, `--dns HOST`, переменная `ADB_SERIAL`.
Захват вывода идёт через `adb exec-out` (нет PTY→CRLF) + `tr -d '\r'` на устройстве.

## Режимы и флаги
| | |
|---|---|
| `diagnose` | только чтение: props, packages, ps, wakelocks, jobscheduler quota, settings, рекомендации |
| `apply` | [1/6]…[6/6]: снимок → debloat → appops → freezer → DNS/анимации/кэш → сводка |
| `restore <dir>` | `pm install-existing --user 0`, `pm enable --user 0`, appops по исходным значениям, `settings delete/put` |
| `--dry-run` | без изменений |
| `--mode=adb\|shizuku\|root`, `--serial=`, `--dns=` | переопределения |
| `--compile` | `cmd package compile -m speed-profile -a` (нагрев 10–30 мин, opt-in) |
| `--force-overlay-disable` | `disable_hw_overlay 1` (на 14T ↑ расход батареи, opt-in) |
| `NO_COLOR=1` | plain-вывод |

## Что меняется (всё в снимке)
`pm uninstall -k --user 0` → при `DELETE_FAILED_USER_RESTRICTED` → `pm disable-user --user 0` → `appops … ignore`.
`RUN_IN_BACKGROUND` / `RUN_ANY_IN_BACKGROUND` только для пакетов реестра.
`cached_apps_freezer` (зондируется вместе с `device_config activity_manager/use_freezer`).
Анимации 0.5, Private DNS hostname, `pm trim-caches 999999999`.
`OVERRIDE_QUOTA_ENFORCEMENT_TO_TOP_STARTED_JOBS` **не применяется** — отладочный compat-флаг Android 16.

## Снимок
`snapshots/<ts>/`: `packages_before.txt`, `appops_before.txt` (`pkg|op|old`), `settings_before.txt` (`ns|key|val`, `__NULL__` = ключа не было), `state.tsv`, `meta.json`, `props.txt`.

## Осторожно
Сделайте бэкап. `com.xiaomi.joyose` (Game Turbo/термал) и весь hardcoded-guard в `lib/actions.sh:is_critical()` не трогаются ни при каких флагах.
`com.miui.systemAdSolution`, `com.xiaomi.tsmclient`, `com.xiaomi.vsimcore`, `com.xiaomi.mi_connect_service`, `com.bsp.catchlog` — только `disable_only`.
После `apply`: перезагрузка + проверка звонков, SMS, Bluetooth, Wi-Fi, камеры, уведомлений.
При проблемах: `./optimize.sh restore <снимок>` (или `optimize.cmd restore …`).

## Лицензия
MIT — см. `LICENSE`.
