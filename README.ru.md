# Droid Tune

[English](README.md)

[![CI](https://img.shields.io/github/actions/workflow/status/D1spell-tech/droid-tune/ci.yml?branch=main&label=CI)](https://github.com/D1spell-tech/droid-tune/actions/workflows/ci.yml) [![License](https://img.shields.io/github/license/D1spell-tech/droid-tune)](LICENSE) [![Android](https://img.shields.io/badge/Android-Termux-3DDC84?logo=android&logoColor=white)](https://termux.dev/) [![Bash](https://img.shields.io/badge/Bash-CLI-4EAA25?logo=gnubash&logoColor=white)](https://www.gnu.org/software/bash/) [![Windows](https://img.shields.io/badge/Windows-CMD-0078D4?logo=windows&logoColor=white)](https://learn.microsoft.com/windows-server/administration/windows-commands/windows-commands) [![Profile](https://img.shields.io/badge/profile-Xiaomi%2014T%20%7C%20HyperOS%203%20%7C%20Android%2016-FF6900)](registry/xiaomi14t_hyperos3.json)

Droid Tune — экспериментальный набор инструментов для диагностики и настройки Android, ориентированный прежде всего на устройства Xiaomi с HyperOS. Основная логика написана на Bash; для Windows предусмотрена отдельная CMD-версия. Доступ к устройству осуществляется через ADB, Shizuku (rish) или root-shell.

> **Текущий профиль:** Xiaomi 14T (degas), HyperOS 3, Android 16. Каталог пакетов не проверен как универсальный список debloat для всех устройств Xiaomi / Redmi / POCO.

## Что уже реализовано

- Диагностика только для чтения: состояние батареи и оценка расхода, RAM и memory pressure, загрузка CPU и активные процессы, wakelock, job quota, thermal status и доступные термодатчики, заполненность хранилища и доступные показатели здоровья eMMC / UFS.
- Рекомендации по пакетам на основе каталога TSV.
- Действия над пакетами (safe_to_remove, disable_only, critical) с дополнительной жёсткой защитой критически важных пакетов.
- Локальные снимки состояния пакетов, исходных режимов AppOps и отдельных настроек перед изменениями.
- Восстановление из выбранного снимка.
- Проверка фактического состояния через повторное чтение после изменений пакетов, AppOps и системных настроек; неподтверждённые операции считаются ошибками.
- Restore проверяет итоговое состояние пакетов, AppOps и настроек и возвращает ненулевой код, если откат выполнен не полностью.
- Режим предварительного просмотра (dry-run), необязательная настройка Private DNS, отключение mobile_data_always_on, компиляция приложений и управление overlay.

Droid Tune **не** прошивает устройство, не разблокирует загрузчик, не изменяет разделы и не использует Fastboot.

## Совместимость

| Среда | Точка входа | Доступ |
|---|---|---|
| Android / Termux | optimize.sh | Shizuku (rish) или root |
| Linux / macOS | optimize.sh | ADB |
| Windows | windows/optimize.cmd | ADB |

Перед реальным apply скрипт проверяет Xiaomi 14T (degas), Android 16 и HyperOS 3 с маркерами production-прошивки: бренд и fingerprint Xiaomi, build type user, release-keys и зелёный Verified Boot. Название HyperOS выводится только при прохождении этих проверок. Это локальные признаки совместимости, а не удалённая криптографическая аттестация от Xiaomi. Другие модели Xiaomi / Redmi / POCO не считаются автоматически совместимыми с каталогом пакетов. Флаг --allow-unsupported-device отключает защиту; использовать его следует только после проверки каждого действия для конкретной модели и прошивки. Команда diagnose остаётся доступной на неизвестных устройствах и не меняет настройки.

## Быстрый запуск

Сначала клонируйте репозиторий и перейдите в его каталог:

```sh
git clone https://github.com/D1spell-tech/droid-tune.git
cd droid-tune
```

### Termux + Shizuku

1. Установите необходимые консольные инструменты:

   ```sh
   pkg update && pkg install -y git bash coreutils grep sed gawk
   ```

2. Включите «Отладку по Wi-Fi», запустите Shizuku и выдайте Termux доступ.
3. Выполните диагностику и предварительный просмотр:

   ```sh
   chmod +x optimize.sh
   ./optimize.sh diagnose
   ./optimize.sh apply --dry-run
   ```

4. Изучите отчёт и список действий. Реальный apply запускайте только после проверки:

   ```sh
   ./optimize.sh apply
   ```

Скрипт ищет rish в PATH, ~/rish, ~/bin/rish и $PREFIX/bin/rish. При необходимости используйте официальный [каталог rish проекта Shizuku](https://github.com/RikkaApps/Shizuku/tree/master/rish), а не сторонние зеркала.

### Root

```sh
chmod +x optimize.sh
./optimize.sh diagnose
./optimize.sh apply --dry-run
./optimize.sh apply
```

### Linux / macOS с ADB

Установите Android Platform Tools, включите USB-отладку и подтвердите RSA-отпечаток устройства:

```sh
./optimize.sh diagnose
./optimize.sh apply --dry-run
./optimize.sh apply --serial=DEVICE_SERIAL
```

Вместо --serial можно задать переменную ADB_SERIAL. Проверка подключения использует тот же serial.

### Windows с ADB

Добавьте adb.exe в PATH либо поместите его в platform-tools в корне репозитория:

```bat
windows\optimize.cmd diagnose
windows\optimize.cmd apply --dry-run
windows\optimize.cmd apply
windows\optimize.cmd restore snapshots\SNAPSHOT_ID
```

Для выбора устройства задайте ADB_SERIAL. В Windows доступны ADB-режим, --dry-run, --dns HOST, --trim-caches, --disable-mobile-data-always-on и --allow-unsupported-device. Bash-опции --compile и --force-overlay-disable в CMD-версии не реализованы. Состояние app freezer только проверяется; автоматически оно не включается.

## Команды и опции

| Команда / опция | Назначение |
|---|---|
| diagnose | Диагностика только для чтения и рекомендации по пакетам; команда по умолчанию. |
| apply | Создать снимок, выполнить действия над пакетами, применить выбранные AppOps и изменить настройки. |
| restore SNAPSHOT_DIR | Восстановить записанные состояния пакетов, AppOps и настроек. |
| --dry-run | Предварительный просмотр без изменений на устройстве. Локальные файлы диагностики и снимка могут создаваться. |
| --mode | Принудительно выбрать транспорт Bash-версии: adb, shizuku или root. |
| --serial=SERIAL | Выбрать ADB-устройство. |
| --dns | Установить Android Private DNS (Bash: --dns=HOST; Windows: --dns HOST). По умолчанию DNS не меняется. |
| --disable-mobile-data-always-on | Установить `global mobile_data_always_on=0`. Не отключает мобильный интернет, но может замедлить переключение с Wi-Fi на мобильную сеть; по умолчанию не применяется. |
| --allow-unsupported-device | Обойти текущую проверку совместимости с Xiaomi 14T. Это не делает список пакетов универсальным: на другом OEM всё равно останется тот же профиль, и его нужно проверять вручную. |
| --compile | Выполнить cmd package compile -m speed-profile -a (только Bash; может занять время и повысить температуру устройства). |
| --force-overlay-disable | Установить disable_hw_overlay=1 (только Bash; необязательная настройка). |
| --trim-caches | Явно запустить pm trim-caches; по умолчанию отключено, поскольку кэш пересоздаётся и первые запуски могут стать медленнее. |
| NO_COLOR=1 | Отключить цветной вывод. |

## Диагностические отчёты

Обе версии записывают исходные показатели без изменения устройства в каталог `diagnostics/`. Windows выводит короткую цветную сводку; полный отчёт и история остаются в `assessment.txt`, `history_summary.txt` и `history.csv`. Сырые сведения о процессах и CPU сохраняются в отдельных файлах и не загромождают консоль. Сначала откройте `assessment.txt`, затем при необходимости изучите исходные файлы:

- `battery.txt`, `battery_sysfs.txt`, `battery_drain.txt` — заряд, температура, состояние батареи со стороны Android, доступные поля циклов / полной ёмкости и системную оценку расхода энергии.
- `meminfo.txt`, `pressure_memory.txt` — общий объём и доступная RAM, а также давление памяти PSI, если оно предоставляется прошивкой.
- `cpu_summary.txt`, `cpuinfo.txt`, `top.txt`, `processes.txt` — load average, число логических ядер, потребление CPU процессами и снимок процессов.
- `thermalservice.txt`, `thermal_zones.txt` — системный thermal status Android и датчики, доступные через thermal service / kernel.
- `storage.txt`, `storage_health.txt` — заполненность раздела данных и доступные показатели ресурса eMMC / UFS.
- Дополнительные отчёты фоновой активности: `wakelocks.txt`, `jobscheduler_quota.txt`, `activity_processes.txt`.
- `history.csv` и `history_summary.txt` сохраняют повторные снимки и показывают число наблюдений, среднее, минимум и максимум.

Сводная оценка в `assessment.txt` — прозрачная эвристика только по реально прочитанным показателям. Важна строка покрытия данными: недоступные датчики и sysfs-поля исключаются из расчёта, а не считаются нулём. Это не процент «оптимизированности» телефона, не сертификат здоровья железа и не бенчмарк до/после. Количество процессов и занятая RAM сами по себе не считаются проблемой. Подробности и ограничения — в [docs/ASSESSMENT.md](docs/ASSESSMENT.md).

ADB / Shizuku не всегда имеют право читать полную ёмкость батареи, счётчик циклов, термодатчики или показатели ресурса накопителя. Такие значения будут отмечены как недоступные; root может открыть часть дополнительных данных, но это зависит от устройства и ядра. Команда диагностики не меняет настройки и не завершает процессы.

## Важные ограничения

- registry/packages.tsv — рабочий каталог пакетов, который читают Bash- и CMD-версии. Совпадение имени пакета не означает, что действие безопасно на любой прошивке.
- registry/xiaomi14t_hyperos3.json хранит описательные метаданные профиля; скрипты читают TSV, а не JSON. См. [docs/REGISTRY.md](docs/REGISTRY.md).
- Снимок не является полной резервной копией и не восстанавливает пользовательские данные.
- pm trim-caches запускается только по явной опции --trim-caches: он очищает пересоздаваемые кэши приложений, которые снимок не восстанавливает.
- Текущий packages.tsv для CMD/Bash всё ещё рассчитан на Xiaomi 14T. --allow-unsupported-device обходит проверку, но не выбирает безопасный профиль для другого производителя.
- Частоты CPU/GPU, governor, scheduler и температурные лимиты не меняются. Состояние app freezer только диагностируется и автоматически не переключается.
- Необязательная компиляция пакетов меняет создаваемые Android оптимизационные артефакты и не отменяется командой restore.
- Сводная диагностическая оценка — только эвристика текущего состояния, а не доказательство оптимизации и не тест до/после. Успешная команда не доказывает улучшение производительности или автономности.
- После применения перезагрузите устройство и проверьте звонки, SMS, мобильную сеть, Wi-Fi, Bluetooth, NFC, уведомления, камеру, банковские приложения и нужные функции Xiaomi.

При сомнениях запустите diagnose, изучите diagnostics/recommendations.txt, затем apply --dry-run. Не применяйте настройки только потому, что пакет присутствует в каталоге.

## Структура репозитория

```text
.github/workflows/ci.yml   CI-проверки
docs/                     Архитектура, каталог пакетов и методика оценки
diagnostics/              Локальные отчёты (игнорируются Git)
lib/                      Bash-модули и оценка состояния
registry/                 Рабочий TSV-каталог и метаданные профиля
snapshots/                Локальные снимки для отката (игнорируются Git)
tests/                    Автономные регрессионные тесты
windows/                  ADB для Windows и diagnostics.ps1
optimize.sh               Точка входа Bash
README.md / README.ru.md  Документация проекта
```

## Разработка

Для автономных проверок нужны Bash и jq:

```sh
bash -n optimize.sh lib/*.sh tests/run.sh
bash tests/run.sh
```

При наличии ShellCheck дополнительно выполните:

```sh
shellcheck --severity=error optimize.sh lib/*.sh tests/run.sh
```

См. [CONTRIBUTING.md](CONTRIBUTING.md), [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/REGISTRY.md](docs/REGISTRY.md), [docs/ASSESSMENT.md](docs/ASSESSMENT.md) и [SUPPORT.md](SUPPORT.md).

## План развития

Это направления дальнейшей разработки, а не уже реализованные функции:

- Дополнительные профили устройств с явной совместимостью и оценкой риска.
- Сравнение показателей до и после изменений при повторяемых условиях тестирования.
- Более глубокая диагностика батареи, температуры и накопителя там, где устройство предоставляет надёжные данные.
- Структурированный формат отчёта и расширение тестов для обеих точек входа.

## Поддержать разработку

Адреса для криптовалютных переводов и информация о них находятся в [FUNDING.md](FUNDING.md).

## Благодарности

Проект реализован самостоятельно. На направление диагностики и исправления проблем повлияли идеи [android-doctor](https://github.com/knowamit/android-doctor).

При составлении каталога пакетов мы сверяли идентификаторы с базой [Universal Android Debloater Next Generation (UAD-ng)](https://github.com/Universal-Debloater-Alliance/universal-android-debloater-next-generation), а именно с файлом [`resources/assets/uad_lists.json`](https://github.com/Universal-Debloater-Alliance/universal-android-debloater-next-generation/blob/61fda8ba7b07aff0fb1351e705455ae3961fb868/resources/assets/uad_lists.json) из зафиксированного коммита [`61fda8b`](https://github.com/Universal-Debloater-Alliance/universal-android-debloater-next-generation/commit/61fda8ba7b07aff0fb1351e705455ae3961fb868) от 21.11.2026. В той версии базы присутствуют 21 из 28 идентификаторов текущего `packages.tsv`; остальные позиции — дополнительные записи и алиасы профиля, которых в этом снимке UAD-ng нет. UAD-ng служит источником для сверки, но не является runtime-зависимостью; приложение UAD-ng в Droid Tune не включено.

**Важно различать уровни риска:** категории UAD-ng (`Recommended`, `Advanced`, `Expert`, `Unsafe`) не равны действиям Droid Tune (`safe_to_remove`, `disable_only`, `critical`). Последние и защита критических пакетов — собственная политика Droid Tune. Категория UAD-ng сама по себе не означает, что пакет можно удалять на этом устройстве. В upstream-репозитории указана лицензия GPL-3.0; её текст сохранён в [`licenses/UAD-NG-GPL-3.0.txt`](licenses/UAD-NG-GPL-3.0.txt).

## Лицензия

Собственный код Droid Tune распространяется по GNU General Public License версии 3.0 (`GPL-3.0-only`). См. [LICENSE](LICENSE). Набор данных UAD-ng также распространяется по GPL-3.0; оригинальный текст лицензии источника сохранён отдельно в [licenses/UAD-NG-GPL-3.0.txt](licenses/UAD-NG-GPL-3.0.txt).

## Отказ от ответственности

Поведение устройства зависит от модели, региона, оператора и версии прошивки. Изменения могут отключить нужные функции. Предварительно сохраните важные данные и запускайте только те действия, последствия которых понятны. Проект предоставляется без гарантий.
