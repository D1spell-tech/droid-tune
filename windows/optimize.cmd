@echo off
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 >nul 2>&1
cd /d "%~dp0.."
set "ROOT_DIR=%CD%"
title Droid Tune - Android optimizer (ADB)

set "ADB=adb.exe"
set "SER="
if defined ADB_SERIAL set "SER=-s %ADB_SERIAL%"
set "REG=registry\packages.tsv"
set "DIAG=diagnostics"
set "ACTION=diagnose"
set "RESTORE_DIR="
set "DRY=0"
set "DNS="
set "ALLOW_UNSUPPORTED=0"
set "TRIM_CACHES=0"
set "DISABLE_MOBILE_DATA_ALWAYS_ON=0"
set "TS="

:parse
if "%~1"=="" goto start
if /i "%~1"=="diagnose" ( set "ACTION=diagnose" & shift & goto parse )
if /i "%~1"=="apply"    ( set "ACTION=apply"    & shift & goto parse )
if /i "%~1"=="restore"  ( set "ACTION=restore" & set "RESTORE_DIR=%~2" & shift & shift & goto parse )
if /i "%~1"=="--dry-run" ( set "DRY=1" & shift & goto parse )
if /i "%~1"=="--allow-unsupported-device" ( set "ALLOW_UNSUPPORTED=1" & shift & goto parse )
if /i "%~1"=="--trim-caches" ( set "TRIM_CACHES=1" & shift & goto parse )
if /i "%~1"=="--disable-mobile-data-always-on" ( set "DISABLE_MOBILE_DATA_ALWAYS_ON=1" & shift & goto parse )
if /i "%~1"=="--dns"    ( set "DNS=%~2" & shift & shift & goto parse )
if /i "%~1"=="-h"       ( goto help )
if /i "%~1"=="--help"   ( goto help )
echo [WARN] Неизвестный аргумент: %~1 & exit /b 2

:help
echo optimize.cmd [diagnose^|apply^|restore snapshots\...] [--dry-run] [--dns HOST] [--trim-caches] [--disable-mobile-data-always-on] [--allow-unsupported-device]
echo По умолчанию Private DNS и mobile_data_always_on не меняются. Переменная: ADB_SERIAL=... ; adb.exe должен быть в PATH.
echo Отключение mobile_data_always_on может замедлить переход с Wi-Fi на мобильную сеть.
exit /b 0

:start
echo ======================================================================
echo  Xiaomi 14T / HyperOS 3 / Android 16 - reversible optimizer (ADB)
echo ======================================================================
echo [WARN] Перед запуском сделайте резервную копию данных. Автор не несёт ответственности за возможные последствия.
echo     Никаких fastboot/flash/разделов. Только pm, appops, settings.

where %ADB% >nul 2>&1
if errorlevel 1 (
  if exist "platform-tools\adb.exe" (
    set "ADB=platform-tools\adb.exe"
  ) else (
    echo [X] adb.exe не найден. Добавьте platform-tools в PATH или положите adb.exe в platform-tools\.
    exit /b 1
  )
)

set "STATE="
for /f "delims=" %%s in ('%ADB% %SER% get-state 2^>nul') do set "STATE=%%s"
if not "%STATE%"=="device" ( echo [X] adb get-state='%STATE%', ожидалось 'device'. & exit /b 1 )
echo [OK] adb get-state=device ^(режим: Windows ADB, exec-out без CRLF^)
if "%DRY%"=="1" echo [WARN] DRY-RUN: изменения не применяются

if not exist "%DIAG%" mkdir "%DIAG%" >nul
if not exist "snapshots" mkdir "snapshots" >nul

REM ─────────────── [1/6] Диагностика (read-only) ───────────────
echo.
echo [1/6] Диагностика...
call :SH "getprop ro.product.model" & set "MODEL=!OUT!"
call :SH "getprop ro.product.brand" & set "BRAND=!OUT!"
call :SH "getprop ro.product.device" & set "DEVICE=!OUT!"
call :SH "getprop ro.product.marketname" & set "MARKET=!OUT!"
call :SH "getprop ro.build.version.release" & set "ANDROID=!OUT!"
call :SH "getprop ro.mi.os.version.name" & set "HYPER_CANDIDATE=!OUT!"
call :SH "getprop ro.build.type" & set "BUILD_TYPE=!OUT!"
call :SH "getprop ro.build.tags" & set "BUILD_TAGS=!OUT!"
call :SH "getprop ro.boot.verifiedbootstate" & set "VERIFIED_BOOT=!OUT!"
call :SH "getprop ro.boot.vbmeta.device_state" & set "VBMETA_STATE=!OUT!"
call :SH "getprop ro.build.fingerprint" & set "FINGERPRINT=!OUT!"
set "HYPEROS_NAME="
set "FIRMWARE_ORIGIN=unverified"
if /i not "!BRAND!"=="Xiaomi" goto firmware_checked
if /i not "!BUILD_TYPE!"=="user" goto firmware_checked
if /i not "!BUILD_TAGS!"=="release-keys" goto firmware_checked
if /i not "!VERIFIED_BOOT!"=="green" goto firmware_checked
if /i not "!FINGERPRINT:~0,7!"=="Xiaomi/" goto firmware_checked
if /i not "!HYPER_CANDIDATE:~0,2!"=="OS" goto firmware_checked
set "HYPEROS_NAME=!HYPER_CANDIDATE!"
set "FIRMWARE_ORIGIN=official_markers"
:firmware_checked
set "HYPER=!HYPEROS_NAME!"
call :SH "getprop ro.build.version.security_patch" & set "PATCH=!OUT!"
call :SH "getprop ro.product.cpu.abi" & set "ABI=!OUT!"
call :SH "id" & set "ID=!OUT!"
set "ROOT_AVAILABLE=0"
set "ROOT_MODE=adb"
call :SH "su -c id -u"
if "!OUT!"=="0" ( set "ROOT_AVAILABLE=1" & set "ROOT_MODE=adb-root-readonly" )
call :SH "cat /proc/meminfo | grep MemTotal" & set "MEM=!OUT!"
call :SH "df -h /data | tail -n 1" & set "DISK=!OUT!"
(
 echo model=!MODEL!
 echo brand=!BRAND!
 echo device=!DEVICE!
 echo marketname=!MARKET!
 echo android=!ANDROID!
 echo hyperos=!HYPEROS_NAME!
 echo hyperos_candidate=!HYPER_CANDIDATE!
 echo firmware_origin=!FIRMWARE_ORIGIN!
 echo build_type=!BUILD_TYPE!
 echo build_tags=!BUILD_TAGS!
 echo verified_boot=!VERIFIED_BOOT!
 echo vbmeta_device_state=!VBMETA_STATE!
 echo fingerprint=!FINGERPRINT!
 echo security_patch=!PATCH!
 echo abi=!ABI!
 echo id=!ID!
 echo mem=!MEM!
 echo disk=!DISK!
 echo privilege_mode=!ROOT_MODE!
 echo root_available=!ROOT_AVAILABLE!
) > "%DIAG%\props.txt"
type "%DIAG%\props.txt"
if defined HYPEROS_NAME echo [OK] HyperOS: !HYPEROS_NAME! ^(official build markers passed^)
if not defined HYPEROS_NAME echo [WARN] HyperOS не маркируется как официальная: проверка Xiaomi/build tags/Verified Boot/fingerprint не пройдена.

REM exec-out = бинарно-чистый вывод; tr -d '\r' на устройстве = второй контур защиты
%ADB% %SER% exec-out "pm list packages -f --user 0 | tr -d '\r'" > "%DIAG%\packages_before.txt" 2>nul
%ADB% %SER% exec-out "pm list packages --user 0 | tr -d '\r'" > "%DIAG%\packages_plain.txt" 2>nul
for /f %%c in ('find /c /v "" ^< "%DIAG%\packages_before.txt"') do set "NPKG=%%c"
echo [OK] Пакетов: !NPKG!
%ADB% %SER% exec-out "ps -A -o PID,USER,STAT,NAME | head -n 80 | tr -d '\r'" > "%DIAG%\processes.txt" 2>nul
%ADB% %SER% exec-out "dumpsys power | grep -i -A 12 'Wake Locks' | head -n 40 | tr -d '\r'" > "%DIAG%\wakelocks.txt" 2>nul
%ADB% %SER% exec-out "dumpsys jobscheduler | grep -i -m 25 quota | tr -d '\r'" > "%DIAG%\jobscheduler_quota.txt" 2>nul
%ADB% %SER% exec-out "{ echo use_freezer=$(device_config get activity_manager_native_boot use_freezer 2>/dev/null); echo cgroup_controllers=$(cat /sys/fs/cgroup/cgroup.controllers 2>/dev/null); dumpsys activity | grep -A 20 'Apps frozen:'; }" > "%DIAG%\freezer_probe.txt" 2>nul

REM Extended read-only health and performance diagnostics.
%ADB% %SER% exec-out "dumpsys battery" > "%DIAG%\battery.txt" 2>&1
%ADB% %SER% exec-out "for f in capacity temp health status cycle_count charge_full charge_full_design current_now voltage_now technology; do p=/sys/class/power_supply/battery/$f; [ -r $p ] && echo $f=$(cat $p); done" > "%DIAG%\battery_sysfs.txt" 2>&1
%ADB% %SER% exec-out "dumpsys batterystats --charged | grep -A 45 'Estimated power use' | head -n 55" > "%DIAG%\battery_drain.txt" 2>&1
%ADB% %SER% exec-out "cat /proc/meminfo" > "%DIAG%\meminfo.txt" 2>&1
%ADB% %SER% exec-out "cat /proc/pressure/memory 2>/dev/null" > "%DIAG%\pressure_memory.txt" 2>&1
%ADB% %SER% exec-out "cat /proc/loadavg; echo cores=$(grep -c ^processor /proc/cpuinfo)" > "%DIAG%\cpu_summary.txt" 2>&1
%ADB% %SER% exec-out "dumpsys cpuinfo | head -n 100" > "%DIAG%\cpuinfo.txt" 2>&1
%ADB% %SER% exec-out "top -n 1 -b -s cpu 2>/dev/null | head -n 80" > "%DIAG%\top.txt" 2>&1
%ADB% %SER% exec-out "dumpsys thermalservice" > "%DIAG%\thermalservice.txt" 2>&1
%ADB% %SER% exec-out "for z in /sys/class/thermal/thermal_zone*; do [ -r $z/temp ] || continue; t=$(cat $z/type 2>/dev/null); v=$(cat $z/temp 2>/dev/null); echo $z,$t,$v; done" > "%DIAG%\thermal_zones.txt" 2>&1
%ADB% %SER% exec-out "for z in /sys/class/thermal/thermal_zone*; do [ -d $z ] || continue; for f in $z/trip_point_*_temp; do [ -r $f ] || continue; n=$(basename $f _temp | sed 's/trip_point_//'); v=$(cat $f 2>/dev/null); t=$(cat $z/type 2>/dev/null); p=$(cat $z/$(basename $f _temp)_type 2>/dev/null); echo $z,$t,$n,$v,$p; done; done" > "%DIAG%\thermal_trip_points.txt" 2>&1
if "!ROOT_AVAILABLE!"=="1" %ADB% %SER% exec-out "su -c 'for p in /sys/devices/system/cpu/cpufreq/policy*/scaling_cur_freq /sys/devices/system/cpu/cpufreq/policy*/scaling_max_freq /sys/devices/system/cpu/cpufreq/policy*/scaling_governor; do [ -r $p ] && echo $(basename $p)=$(cat $p); done; for f in /sys/class/mmc_host/mmc0/mmc0:*/life_time /sys/class/mmc_host/mmc0/mmc0:*/pre_eol_info; do [ -r $f ] && echo $(basename $f)=$(cat $f); done'" > "%DIAG%\root_diagnostics.txt" 2>&1
%ADB% %SER% exec-out "df -k /data" > "%DIAG%\storage.txt" 2>&1
%ADB% %SER% exec-out "for f in /sys/class/mmc_host/mmc0/mmc0:*/life_time /sys/class/mmc_host/mmc0/mmc0:*/pre_eol_info /sys/devices/platform/*/health_descriptor/life_time_estimation_a /sys/devices/platform/*/health_descriptor/life_time_estimation_b; do [ -r $f ] || continue; echo $(basename $f)=$(cat $f); done" > "%DIAG%\storage_health.txt" 2>&1


echo     Android 16: OVERRIDE_QUOTA_ENFORCEMENT_TO_TOP_STARTED_JOBS НЕ применяется; упор на appops.

set "NREC=0"
if exist "%DIAG%\recommendations.txt" del "%DIAG%\recommendations.txt" >nul
> "%DIAG%\recommendations.txt" echo # Installed package matches from the active registry; empty means zero matches.
for /f "usebackq eol=# tokens=1,2,3 delims=|" %%a in ("%REG%") do (
  if not "%%b"=="critical" (
    findstr /x /c:"package:%%a" "%DIAG%\packages_before.txt" >nul 2>&1
    if not errorlevel 1 (
      >>"%DIAG%\recommendations.txt" echo %%a^|%%b^|%%c
      set /a NREC+=1
    ) else (
      findstr /x /c:"%%a" "%DIAG%\packages_plain.txt" >nul 2>&1
      if not errorlevel 1 ( >>"%DIAG%\recommendations.txt" echo %%a^|%%b^|%%c & set /a NREC+=1 )
    )
  )
)
echo [OK] Найдено мусорных пакетов: !NREC!
echo [WARN] Профиль пакетов предназначен для Xiaomi 14T (degas) / HyperOS 3 / Android 16.

if /i "%ACTION%"=="diagnose" (
  echo [OK] Диагностика завершена. Изменений не вносилось.
  call :REPORT
  echo      Для применения: optimize.cmd apply
  exit /b 0
)

REM ─────────────── [2/6] Снимок / откат ───────────────
if /i "%ACTION%"=="restore" (
  if "%RESTORE_DIR%"=="" ( echo [X] Укажите каталог снимка. & exit /b 2 )
  if not exist "%RESTORE_DIR%\" ( echo [X] Каталог не найден: %RESTORE_DIR% & exit /b 2 )
  echo.
  echo [2/6] Откат из %RESTORE_DIR%...
  call :RESTORE "%RESTORE_DIR%"
  set "RESTORE_EXIT=!ERRORLEVEL!"
  echo [6/6] Готово. Перезагрузите устройство; проверьте звонки, SMS, BT, Wi-Fi, камеру, уведомления.
  call :REPORT
  if not "!RESTORE_EXIT!"=="0" exit /b 1
  exit /b 0
)

if /i not "%ACTION%"=="apply" goto apply_guard_done
if "%DRY%"=="1" goto apply_guard_done
if "%ALLOW_UNSUPPORTED%"=="1" goto apply_guard_done
set "UNSUPPORTED=0"
set "MODEL_MATCH=0"
REM Xiaomi 14T model prop may be a numeric SKU (2406APNFAG); check market name too.
set "MODEL_CHECK=!MODEL:14T=!"
set "MARKET_CHECK=!MARKET:14T=!"
if /i not "!MODEL_CHECK!"=="!MODEL!" set "MODEL_MATCH=1"
if /i not "!MARKET_CHECK!"=="!MARKET!" set "MODEL_MATCH=1"
if /i not "!BRAND!"=="Xiaomi" set "UNSUPPORTED=1"
if "!MODEL_MATCH!"=="0" set "UNSUPPORTED=1"
if /i not "!DEVICE!"=="degas" set "UNSUPPORTED=1"
if not "!ANDROID!"=="16" set "UNSUPPORTED=1"
if not "!FIRMWARE_ORIGIN!"=="official_markers" set "UNSUPPORTED=1"
if /i not "!HYPEROS_NAME:~0,3!"=="OS3" set "UNSUPPORTED=1"
if "!UNSUPPORTED!"=="1" goto unsupported_apply
goto apply_guard_done

:unsupported_apply
echo [X] Apply заблокирован: профиль рассчитан на Xiaomi 14T (degas), Android 16 и HyperOS 3 с признаками официальной прошивки.
echo     Проверьте registry\packages.tsv и прошивку. Для другого устройства используйте --allow-unsupported-device только после проверки.
exit /b 3

:apply_guard_done
set /a APPLY_ERRORS=0
call :TIMESTAMP
set "SNAP=snapshots\%TS%"
mkdir "%SNAP%" >nul 2>&1
copy /y "%DIAG%\packages_before.txt" "%SNAP%\packages_before.txt" >nul
copy /y "%DIAG%\props.txt"           "%SNAP%\props.txt"           >nul
type nul > "%SNAP%\state.tsv"
type nul > "%SNAP%\settings_before.txt"
type nul > "%SNAP%\appops_before.txt"
(
 echo {
 echo   "timestamp": "%TS%",
 echo   "model": "!MODEL!",
 echo   "android": "!ANDROID!",
 echo   "hyperos": "!HYPER!",
 echo   "privilege_mode": "adb-windows",
 echo   "reversible": true
 echo }
) > "%SNAP%\meta.json"
echo.
echo [2/6] Снимок: %CD%\%SNAP%

REM ─────────────── [3/6] Debloat ───────────────
echo.
echo [3/6] Debloat ^(обратимый^)...
set /a CU=0 & set /a CDIS=0 & set /a CS=0
for /f "usebackq eol=# tokens=1,2,3 delims=|" %%a in ("%REG%") do (
  call :ISCRIT "%%a"
  if "!CRIT!"=="1" (
    echo [WARN] Защищено critical: %%a
    set /a CS+=1
  ) else (
    set "PKG_INSTALLED=0"
    findstr /x /c:"package:%%a" "%DIAG%\packages_before.txt" >nul 2>&1
    if not errorlevel 1 set "PKG_INSTALLED=1"
    if "!PKG_INSTALLED!"=="0" (
      findstr /x /c:"%%a" "%DIAG%\packages_plain.txt" >nul 2>&1
      if not errorlevel 1 set "PKG_INSTALLED=1"
    )
    if "!PKG_INSTALLED!"=="1" (
      call :DEBLOAT "%%a" "%%b"
    ) else (
      echo [·] %%a - не установлен
      set /a CS+=1
    )
  )
)
echo [OK] Удалено: !CU! · Отключено/ограничено: !CDIS! · Пропущено: !CS!

REM ─────────────── [4/6] appops + freezer ───────────────
echo.
echo [4/6] Ограничение фоновой активности...
for /f "usebackq eol=# tokens=1,2 delims=|" %%a in ("%REG%") do (
  if not "%%b"=="critical" (
    call :ISCRIT "%%a"
    if "!CRIT!"=="0" (
      set "PKG_INSTALLED=0"
      findstr /x /c:"package:%%a" "%DIAG%\packages_before.txt" >nul 2>&1
      if not errorlevel 1 set "PKG_INSTALLED=1"
      if "!PKG_INSTALLED!"=="0" (
        findstr /x /c:"%%a" "%DIAG%\packages_plain.txt" >nul 2>&1
        if not errorlevel 1 set "PKG_INSTALLED=1"
      )
      if "!PKG_INSTALLED!"=="1" (
        call :APPOPS "%%a" "RUN_IN_BACKGROUND" "ignore"
        call :APPOPS "%%a" "RUN_ANY_IN_BACKGROUND" "ignore"
      )
    )
  )
)
set "FREEZER_CONFIG=0"
set "FREEZER_CGROUP=0"
findstr /i /c:"use_freezer=true" "%DIAG%\freezer_probe.txt" >nul 2>&1
if not errorlevel 1 set "FREEZER_CONFIG=1"
findstr /i /c:"cgroup_controllers=" "%DIAG%\freezer_probe.txt" | findstr /i /c:"freezer" >nul 2>&1
if not errorlevel 1 set "FREEZER_CGROUP=1"
if "!FREEZER_CONFIG!"=="1" if "!FREEZER_CGROUP!"=="1" (
  echo [·] App freezer уже включён и cgroup v2 freezer доступен.
) else (
  echo [·] App freezer: поддержка не подтверждена; автоматически не включаем.
)

REM ─────────────── [5/6] DNS / анимации / опциональная очистка кэша ───────────────
echo.
echo [5/6] DNS / анимации / очистка кэша...
if "%DRY%"=="0" (
  if defined DNS (
    call :SETVAL "global" "private_dns_specifier" "%DNS%"
    if errorlevel 1 (
      echo [WARN] Private DNS mode не включён: hostname сервера не удалось подтвердить.
    ) else (
      call :SETVAL "global" "private_dns_mode" "hostname"
    )
  ) else (
    echo [·] Private DNS не меняется.
  )
  call :SETVAL "global" "animator_duration_scale" "0"
  call :SETVAL "global" "window_animation_scale" "0"
  call :SETVAL "global" "transition_animation_scale" "0"
  if "%DISABLE_MOBILE_DATA_ALWAYS_ON%"=="1" (
    echo [WARN] Отключаем always-on мобильную сеть; переключение с Wi-Fi может стать медленнее.
    call :SETVAL "global" "mobile_data_always_on" "0"
  ) else (
    echo [·] mobile_data_always_on не меняется.
  )
  if "%TRIM_CACHES%"=="1" (
    call :SH "pm trim-caches 999999999"
    if errorlevel 1 (
      echo [WARN] trim-caches завершился ошибкой: !OUT!
      set /a APPLY_ERRORS+=1
    ) else (
      echo !OUT! | findstr /i /c:"Error:" /c:"Unknown" >nul
      if not errorlevel 1 (
        echo [WARN] trim-caches: !OUT!
        set /a APPLY_ERRORS+=1
      ) else (
        echo [OK] Запрос trim-caches выполнен.
      )
    )
  ) else (
    echo [·] trim-caches пропущен ^(необязательная опция --trim-caches^).
  )
  echo [·] disable_hw_overlay не трогаем ^(opt-in в Bash: --force-overlay-disable^)
) else echo [dry] DNS=%DNS%, анимации=0, freezer=без изменений, trim-caches=%TRIM_CACHES%, disable-mobile-data-always-on=%DISABLE_MOBILE_DATA_ALWAYS_ON%

REM ─────────────── [6/6] Сводка ───────────────
echo.
echo [6/6] Сводка
echo   Режим        : Windows ADB ^(exec-out^)
echo   Удалено      : !CU!
echo   Отключено    : !CDIS!
echo   Пропущено    : !CS!
if defined DNS (set "DNS_LABEL=%DNS%") else set "DNS_LABEL=без изменений"
echo   DNS          : !DNS_LABEL!
echo   Подтверждено настроек/AppOps : см. state.tsv
echo   Ошибок/неподтверждений       : !APPLY_ERRORS!
echo [OK] Снимок: %CD%\%SNAP%
echo   Команда отката:
echo     optimize.cmd restore %SNAP%
echo.
echo [WARN] Рекомендуется перезагрузка и проверка: звонки, SMS, Bluetooth, Wi-Fi, камера, уведомления.
call :REPORT
if not "!APPLY_ERRORS!"=="0" (
  echo [WARN] Применение завершилось частично. Проверьте ошибки выше и используйте снимок для отката.
  exit /b 1
)
exit /b 0

REM ═══════════════════ Подпрограммы ═══════════════════

:REPORT
call :REFRESH_REPORT_DATA
where pwsh >nul 2>&1
if not errorlevel 1 (
  pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File "windows\diagnostics.ps1" -ReportDirectory "%ROOT_DIR%\%DIAG%"
  if errorlevel 1 echo [WARN] Не удалось сформировать assessment.txt; исходные диагностики сохранены.
  exit /b 0
)
where powershell >nul 2>&1
if errorlevel 1 (
  echo [WARN] PowerShell не найден: assessment.txt не сформирован.
) else (
  powershell -NoLogo -NoProfile -ExecutionPolicy Bypass -File "windows\diagnostics.ps1" -ReportDirectory "%ROOT_DIR%\%DIAG%"
  if errorlevel 1 echo [WARN] Не удалось сформировать assessment.txt; исходные диагностики сохранены.
)
exit /b 0

:REFRESH_REPORT_DATA
%ADB% %SER% exec-out "dumpsys battery" > "%DIAG%\battery.txt" 2>&1
%ADB% %SER% exec-out "for f in capacity temp health status cycle_count charge_full charge_full_design current_now voltage_now technology; do p=/sys/class/power_supply/battery/$f; [ -r $p ] && echo $f=$(cat $p); done" > "%DIAG%\battery_sysfs.txt" 2>&1
%ADB% %SER% exec-out "cat /proc/meminfo" > "%DIAG%\meminfo.txt" 2>&1
%ADB% %SER% exec-out "cat /proc/pressure/memory 2>/dev/null" > "%DIAG%\pressure_memory.txt" 2>&1
%ADB% %SER% exec-out "cat /proc/loadavg; echo cores=$(grep -c ^processor /proc/cpuinfo)" > "%DIAG%\cpu_summary.txt" 2>&1
%ADB% %SER% exec-out "dumpsys cpuinfo | head -n 100" > "%DIAG%\cpuinfo.txt" 2>&1
%ADB% %SER% exec-out "dumpsys thermalservice" > "%DIAG%\thermalservice.txt" 2>&1
%ADB% %SER% exec-out "for z in /sys/class/thermal/thermal_zone*; do [ -r $z/temp ] || continue; t=$(cat $z/type 2>/dev/null); v=$(cat $z/temp 2>/dev/null); echo $z,$t,$v; done" > "%DIAG%\thermal_zones.txt" 2>&1
%ADB% %SER% exec-out "for z in /sys/class/thermal/thermal_zone*; do [ -d $z ] || continue; for f in $z/trip_point_*_temp; do [ -r $f ] || continue; n=$(basename $f _temp | sed 's/trip_point_//'); v=$(cat $f 2>/dev/null); t=$(cat $z/type 2>/dev/null); p=$(cat $z/$(basename $f _temp)_type 2>/dev/null); echo $z,$t,$n,$v,$p; done; done" > "%DIAG%\thermal_trip_points.txt" 2>&1
%ADB% %SER% exec-out "df -k /data" > "%DIAG%\storage.txt" 2>&1
%ADB% %SER% exec-out "for f in /sys/class/mmc_host/mmc0/mmc0:*/life_time /sys/class/mmc_host/mmc0/mmc0:*/pre_eol_info /sys/devices/platform/*/health_descriptor/life_time_estimation_a /sys/devices/platform/*/health_descriptor/life_time_estimation_b; do [ -r $f ] || continue; echo $(basename $f)=$(cat $f); done" > "%DIAG%\storage_health.txt" 2>&1
exit /b 0

:SH
REM %~1 = команда устройства; OUT получает вывод, SH_RC — код удалённой команды.
REM exec-out сам по себе не гарантирует передачу remote exit-code, поэтому добавляем маркер.
set "OUT="
set "SH_REMOTE_RC="
set "SH_RC=127"
set "SH_TMP=%TEMP%\droid-tune-sh-%RANDOM%-%RANDOM%.tmp"
%ADB% %SER% exec-out "%~1; echo __DROID_TUNE_RC__$?" > "%SH_TMP%" 2>&1
set "ADB_RC=!ERRORLEVEL!"
for /f "usebackq delims=" %%o in ("%SH_TMP%") do (
  set "SH_LINE=%%o"
  if "!SH_LINE:~0,17!"=="__DROID_TUNE_RC__" (
    set "SH_REMOTE_RC=!SH_LINE:__DROID_TUNE_RC__=!"
  ) else (
    set "OUT=!OUT!%%o "
  )
)
del "%SH_TMP%" >nul 2>&1
if defined SH_REMOTE_RC (
  set "SH_RC=!SH_REMOTE_RC!"
) else (
  echo [WARN] ADB не вернул маркер кода удалённой команды: %~1
  set "SH_RC=127"
)
set "OUT=!OUT:~0,-1!"
if not "!SH_RC!"=="0" exit /b 1
exit /b 0

:TIMESTAMP
for /f "delims=" %%i in ('powershell -NoProfile -Command "Get-Date -Format yyyyMMdd-HHmmss-fff" 2^>nul') do set "TS=%%i"
if not defined TS set "TS=%DATE:~6,4%%DATE:~3,2%%DATE:~0,2%-%TIME:~0,2%%TIME:~3,2%%TIME:~6,2%"
set "TS=%TS: =0%"
set "TS=%TS::=%"
set "TS=%TS:/=%"
exit /b 0

:ISCRIT
set "CRIT=0"
for %%p in (com.google.android.gms com.google.android.gsf com.android.vending com.android.phone com.android.providers.telephony com.android.settings com.android.systemui com.miui.securitycenter com.miui.home com.miui.rom com.miui.notification com.xiaomi.finddevice com.xiaomi.joyose com.android.updater com.xiaomi.ota com.android.server.telecom com.xiaomi.xmsf com.miui.core com.miui.system) do (
  if /i "%~1"=="%%p" set "CRIT=1"
)
exit /b 0

:DEBLOAT
if "%DRY%"=="1" ( echo [dry] %~2 %~1 & exit /b 0 )
call :SH "pm list packages -d --user 0"
if errorlevel 1 (
  echo [WARN] Не удалось проверить исходное enabled-состояние %~1
  set /a APPLY_ERRORS+=1
  exit /b 0
)
if not "!OUT:package:%~1=!"=="!OUT!" (
  echo [·] %~1 уже отключён до запуска; исходное состояние сохраняется
  exit /b 0
)
if /i "%~2"=="disable_only" goto :dis

call :SH "pm uninstall -k --user 0 %~1"
if errorlevel 1 (
  echo [WARN] uninstall %~1 завершился ошибкой: !OUT!
  goto :dis
)
echo !OUT! | findstr /i /c:"Error:" /c:"DELETE_FAILED" >nul
if not errorlevel 1 (
  echo [WARN] uninstall %~1: !OUT!
  goto :dis
)
call :SH "pm list packages --user 0"
if errorlevel 1 (
  echo [WARN] Не удалось проверить результат uninstall для %~1
  set /a APPLY_ERRORS+=1
  goto :dis
)
if not "!OUT:package:%~1=!"=="!OUT!" (
  echo [WARN] uninstall %~1 сообщил об успехе, но пакет всё ещё установлен
  goto :dis
)
>>"%SNAP%\state.tsv" echo uninstalled^|%~1
echo [OK] uninstall подтверждён Package Manager: %~1
set /a CU+=1
exit /b 0

:dis
call :SH "pm disable-user --user 0 %~1"
if errorlevel 1 (
  echo [WARN] disable-user %~1 завершился ошибкой: !OUT!
  goto :appops_fallback
)
call :SH "pm list packages -d --user 0"
if errorlevel 1 (
  echo [WARN] Не удалось проверить состояние disable-user для %~1
  set /a APPLY_ERRORS+=1
  goto :appops_fallback
)
if "!OUT:package:%~1=!"=="!OUT!" (
  echo [WARN] disable-user %~1 не подтверждён Package Manager: !OUT!
  goto :appops_fallback
)
>>"%SNAP%\state.tsv" echo disabled^|%~1
echo [OK] disabled-user подтверждён: %~1
set /a CDIS+=1
exit /b 0

:appops_fallback
echo [WARN] disable-user %~1 не сработал, пробуем AppOps
call :APPOPS "%~1" "RUN_IN_BACKGROUND" "ignore"
set "APPOPS_FIRST=!ERRORLEVEL!"
call :APPOPS "%~1" "RUN_ANY_IN_BACKGROUND" "ignore"
set "APPOPS_SECOND=!ERRORLEVEL!"
if "!APPOPS_FIRST!"=="0" if "!APPOPS_SECOND!"=="0" (
  set /a CDIS+=1
) else (
  echo [WARN] AppOps применён не полностью для %~1
)
exit /b 0

:APPOPS
REM %~1 pkg, %~2 op, %~3 mode; исходный режим читаем и сохраняем до изменения.
if "%DRY%"=="1" exit /b 0
set "SAVE_OLD=1"
if exist "%SNAP%\appops_before.txt" (
  findstr /l /b /i /c:"%~1|%~2|" "%SNAP%\appops_before.txt" >nul 2>&1
  if not errorlevel 1 set "SAVE_OLD=0"
)
if "!SAVE_OLD!"=="1" (
  call :APPOPS_GET "%~1" "%~2"
  if errorlevel 1 (
    echo [WARN] Не удалось прочитать исходный AppOps %~1 %~2
    set /a APPLY_ERRORS+=1
    exit /b 1
  )
  >>"%SNAP%\appops_before.txt" echo %~1^|%~2^|!APPMODE!
)
call :SH "appops set %~1 %~2 %~3"
if errorlevel 1 (
  echo [WARN] appops set %~1 %~2 завершился ошибкой: !OUT!
  set /a APPLY_ERRORS+=1
  exit /b 1
)
echo !OUT! | findstr /i /c:"Error:" /c:"Unknown operation" >nul
if not errorlevel 1 (
  echo [WARN] appops set %~1 %~2: !OUT!
  set /a APPLY_ERRORS+=1
  exit /b 1
)
call :APPOPS_GET "%~1" "%~2"
if errorlevel 1 (
  echo [WARN] Не удалось прочитать AppOps после изменения: %~1 %~2
  set /a APPLY_ERRORS+=1
  exit /b 1
)
if /i not "!APPMODE!"=="%~3" (
  echo [WARN] AppOps %~1 %~2: ожидалось %~3, прочитано !APPMODE!
  set /a APPLY_ERRORS+=1
  exit /b 1
)
>>"%SNAP%\state.tsv" echo appops^|%~1^|%~2
echo [OK] AppOps %~1 %~2 подтверждён: !APPMODE!
exit /b 0

:APPOPS_GET
REM Возвращает APPMODE=явный режим или __DEFAULT__ при отсутствии override.
set "APPMODE=__DEFAULT__"
call :SH "appops get %~1 %~2"
if errorlevel 1 exit /b 1
if not defined OUT exit /b 1
echo !OUT! | findstr /i /c:"Error:" /c:"Unknown operation" /c:"Can't find" >nul
if not errorlevel 1 exit /b 1
set "APP_LINE=!OUT:*%~2:=!"
if not "!APP_LINE!"=="!OUT!" (
  for /f "tokens=1 delims=; " %%m in ("!APP_LINE!") do set "APPMODE=%%m"
)
if /i "!APPMODE!"=="__DEFAULT__" exit /b 0
for %%m in (allow ignore deny default foreground foreground-service errored) do (
  if /i "!APPMODE!"=="%%m" exit /b 0
)
exit /b 1

:GETSET
call :SH "settings get %~1 %~2"
if errorlevel 1 (
  set "VAL=__READ_ERROR__"
  exit /b 1
)
echo !OUT! | findstr /i /c:"Error:" /c:"Invalid setting" >nul
if not errorlevel 1 (
  set "VAL=__READ_ERROR__"
  exit /b 1
)
set "VAL=!OUT!"
if /i "!VAL!"=="null" set "VAL=__NULL__"
if not defined VAL set "VAL=__NULL__"
exit /b 0

:SETVAL
call :GETSET "%~1" "%~2"
if errorlevel 1 (
  echo [WARN] Не удалось прочитать исходное значение settings %~1 %~2; изменение пропущено.
  set /a APPLY_ERRORS+=1
  exit /b 1
)
set "SAVE_OLD=1"
if exist "%SNAP%\settings_before.txt" (
  findstr /l /b /i /c:"%~1|%~2|" "%SNAP%\settings_before.txt" >nul 2>&1
  if not errorlevel 1 set "SAVE_OLD=0"
)
if "!SAVE_OLD!"=="1" >>"%SNAP%\settings_before.txt" echo %~1^|%~2^|!VAL!

call :SH "settings put %~1 %~2 %~3"
if errorlevel 1 (
  echo [WARN] settings put %~1 %~2 завершился ошибкой: !OUT!
  set /a APPLY_ERRORS+=1
  exit /b 1
)
echo !OUT! | findstr /i /c:"Error:" /c:"Invalid" >nul
if not errorlevel 1 (
  echo [WARN] settings put %~1 %~2: !OUT!
  set /a APPLY_ERRORS+=1
  exit /b 1
)
call :GETSET "%~1" "%~2"
if errorlevel 1 (
  echo [WARN] Не удалось прочитать settings %~1 %~2 после изменения.
  set /a APPLY_ERRORS+=1
  exit /b 1
)
if not "!VAL!"=="%~3" (
  echo [WARN] settings %~1 %~2: ожидалось %~3, прочитано !VAL!
  set /a APPLY_ERRORS+=1
  exit /b 1
)
>>"%SNAP%\state.tsv" echo setting^|%~1^|%~2
echo [OK] settings %~1 %~2 подтверждён: !VAL!
exit /b 0

:RESTORE
REM %~1 = каталог снимка. Каждую операцию подтверждаем чтением после записи.
set "D=%~1"
set /a RESTORE_ERRORS=0
if exist "%D%\state.tsv" (
  for /f "usebackq eol=# tokens=1,2,3 delims=|" %%a in ("%D%\state.tsv") do (
    if /i "%%a"=="uninstalled" (
      call :SH "pm install-existing --user 0 %%b"
      if errorlevel 1 (
        echo [WARN] install-existing %%b: !OUT!
        set /a RESTORE_ERRORS+=1
      )
      call :SH "pm enable --user 0 %%b"
      if errorlevel 1 (
        echo [WARN] pm enable %%b: !OUT!
        set /a RESTORE_ERRORS+=1
      )
      call :VERIFY_PACKAGE_ENABLED "%%b"
      if errorlevel 1 set /a RESTORE_ERRORS+=1
    )
    if /i "%%a"=="disabled" (
      call :SH "pm enable --user 0 %%b"
      if errorlevel 1 (
        echo [WARN] pm enable %%b: !OUT!
        set /a RESTORE_ERRORS+=1
      )
      call :VERIFY_PACKAGE_ENABLED "%%b"
      if errorlevel 1 set /a RESTORE_ERRORS+=1
    )
  )
)
if exist "%D%\appops_before.txt" (
  for /f "usebackq eol=# tokens=1,2,3 delims=|" %%a in ("%D%\appops_before.txt") do (
    set "EXPECTED=%%c"
    set "OLD=%%c"
    if /i "!OLD!"=="__DEFAULT__" set "OLD=default"
    call :SH "appops set %%a %%b !OLD!"
    if errorlevel 1 (
      echo [WARN] appops restore %%a %%b: !OUT!
      set /a RESTORE_ERRORS+=1
    ) else (
      call :APPOPS_GET "%%a" "%%b"
      if errorlevel 1 (
        echo [WARN] Не удалось проверить откат AppOps %%a %%b
        set /a RESTORE_ERRORS+=1
      ) else if /i "!EXPECTED!"=="__DEFAULT__" (
        if /i not "!APPMODE!"=="__DEFAULT__" (
          echo [WARN] AppOps %%a %%b: ожидался default, прочитано !APPMODE!
          set /a RESTORE_ERRORS+=1
        )
      ) else if /i not "!APPMODE!"=="!EXPECTED!" (
        echo [WARN] AppOps %%a %%b: ожидалось !EXPECTED!, прочитано !APPMODE!
        set /a RESTORE_ERRORS+=1
      )
    )
  )
)
if exist "%D%\settings_before.txt" (
  for /f "usebackq eol=# tokens=1,2,3 delims=|" %%a in ("%D%\settings_before.txt") do (
    set "EXPECTED=%%c"
    if /i "%%c"=="__NULL__" (
      call :SH "settings delete %%a %%b"
    ) else (
      call :SH "settings put %%a %%b %%c"
    )
    if errorlevel 1 (
      echo [WARN] settings restore %%a %%b: !OUT!
      set /a RESTORE_ERRORS+=1
    ) else (
      call :GETSET "%%a" "%%b"
      if errorlevel 1 (
        echo [WARN] Не удалось проверить откат settings %%a %%b
        set /a RESTORE_ERRORS+=1
      ) else if /i "!EXPECTED!"=="__NULL__" (
        if /i not "!VAL!"=="__NULL__" (
          echo [WARN] settings %%a %%b: ожидался null, прочитано !VAL!
          set /a RESTORE_ERRORS+=1
        )
      ) else if not "!VAL!"=="!EXPECTED!" (
        echo [WARN] settings %%a %%b: ожидалось !EXPECTED!, прочитано !VAL!
        set /a RESTORE_ERRORS+=1
      )
    )
  )
)
if not "!RESTORE_ERRORS!"=="0" (
  echo [WARN] Откат завершился с ошибками: !RESTORE_ERRORS!. Проверьте сообщения выше.
  exit /b 1
)
echo [OK] Откат завершён; AppOps и settings проверены чтением.
exit /b 0

:VERIFY_PACKAGE_ENABLED
REM %~1 = package. Confirm Package Manager lists it as installed and enabled.
call :SH "pm list packages --user 0"
if errorlevel 1 (
  echo [WARN] Не удалось проверить наличие пакета %~1: !OUT!
  exit /b 1
)
if "!OUT:package:%~1=!"=="!OUT!" (
  echo [WARN] Пакет %~1 отсутствует после отката.
  exit /b 1
)
call :SH "pm list packages -d --user 0"
if errorlevel 1 (
  echo [WARN] Не удалось проверить enabled-состояние %~1: !OUT!
  exit /b 1
)
if not "!OUT:package:%~1=!"=="!OUT!" (
  echo [WARN] Пакет %~1 всё ещё отключён после отката.
  exit /b 1
)
echo [OK] Пакет %~1 установлен и включён.
exit /b 0
