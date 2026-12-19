@echo off
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 >nul 2>&1
cd /d "%~dp0.."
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
set "TS="

:parse
if "%~1"=="" goto start
if /i "%~1"=="diagnose" ( set "ACTION=diagnose" & shift & goto parse )
if /i "%~1"=="apply"    ( set "ACTION=apply"    & shift & goto parse )
if /i "%~1"=="restore"  ( set "ACTION=restore" & set "RESTORE_DIR=%~2" & shift & shift & goto parse )
if /i "%~1"=="--dry-run" ( set "DRY=1" & shift & goto parse )
if /i "%~1"=="--allow-unsupported-device" ( set "ALLOW_UNSUPPORTED=1" & shift & goto parse )
if /i "%~1"=="--dns"    ( set "DNS=%~2" & shift & shift & goto parse )
if /i "%~1"=="-h"       ( goto help )
if /i "%~1"=="--help"   ( goto help )
echo [!] Неизвестный аргумент: %~1 & exit /b 2

:help
echo optimize.cmd [diagnose^|apply^|restore snapshots\...] [--dry-run] [--dns HOST] [--allow-unsupported-device]
echo По умолчанию Private DNS не меняется. Переменная: ADB_SERIAL=... ; adb.exe должен быть в PATH.
exit /b 0

:start
echo ======================================================================
echo  Xiaomi 14T / HyperOS 3 / Android 16 - reversible optimizer (ADB)
echo ======================================================================
echo [!] Перед запуском сделайте резервную копию данных. Автор не несёт ответственности за возможные последствия.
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
if "%DRY%"=="1" echo [!] DRY-RUN: изменения не применяются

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
call :SH "getprop ro.mi.os.version.name" & set "HYPER=!OUT!"
if "!HYPER!"=="" call :SH "getprop ro.miui.ui.version.name" & set "HYPER=!OUT!"
call :SH "getprop ro.build.version.security_patch" & set "PATCH=!OUT!"
call :SH "getprop ro.product.cpu.abi" & set "ABI=!OUT!"
call :SH "id" & set "ID=!OUT!"
call :SH "cat /proc/meminfo | grep MemTotal" & set "MEM=!OUT!"
call :SH "df -h /data | tail -n 1" & set "DISK=!OUT!"
(
 echo model=!MODEL!
 echo brand=!BRAND!
 echo device=!DEVICE!
 echo marketname=!MARKET!
 echo android=!ANDROID!
 echo hyperos=!HYPER!
 echo security_patch=!PATCH!
 echo abi=!ABI!
 echo id=!ID!
 echo mem=!MEM!
 echo disk=!DISK!
 echo privilege_mode=adb
) > "%DIAG%\props.txt"
type "%DIAG%\props.txt"

REM exec-out = бинарно-чистый вывод; tr -d '\r' на устройстве = второй контур защиты
%ADB% %SER% exec-out "pm list packages -f --user 0 | tr -d '\r'" > "%DIAG%\packages_before.txt" 2>nul
%ADB% %SER% exec-out "pm list packages --user 0 | tr -d '\r'" > "%DIAG%\packages_plain.txt" 2>nul
for /f %%c in ('find /c /v "" ^< "%DIAG%\packages_before.txt"') do set "NPKG=%%c"
echo [OK] Пакетов: !NPKG!
%ADB% %SER% exec-out "ps -A -o PID,USER,STAT,NAME | head -n 80 | tr -d '\r'" > "%DIAG%\processes.txt" 2>nul
%ADB% %SER% exec-out "dumpsys power | grep -i -A 12 'Wake Locks' | head -n 40 | tr -d '\r'" > "%DIAG%\wakelocks.txt" 2>nul
%ADB% %SER% exec-out "dumpsys jobscheduler | grep -i -m 25 quota | tr -d '\r'" > "%DIAG%\jobscheduler_quota.txt" 2>nul
%ADB% %SER% exec-out "device_config get activity_manager use_freezer | tr -d '\r'" > "%DIAG%\freezer_probe.txt" 2>nul
echo     Android 16: OVERRIDE_QUOTA_ENFORCEMENT_TO_TOP_STARTED_JOBS НЕ применяется; упор на appops.

set "NREC=0"
if exist "%DIAG%\recommendations.txt" del "%DIAG%\recommendations.txt" >nul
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
echo [!] Профиль пакетов предназначен для Xiaomi 14T (corot) / HyperOS 3 / Android 16.

if /i "%ACTION%"=="diagnose" (
  echo [OK] Диагностика завершена. Изменений не вносилось. Отчёт: %DIAG%\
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
  echo [6/6] Готово. Перезагрузите устройство; проверьте звонки, SMS, BT, Wi-Fi, камеру, уведомления.
  exit /b 0
)

if /i "%ACTION%"=="apply" if "%DRY%"=="0" if "%ALLOW_UNSUPPORTED%"=="0" (
  set "UNSUPPORTED=0"
  if /i not "!BRAND!"=="Xiaomi" set "UNSUPPORTED=1"
  echo(!MODEL! | findstr /i /c:"14T" >nul || set "UNSUPPORTED=1"
  if /i not "!DEVICE!"=="corot" set "UNSUPPORTED=1"
  if not "!ANDROID!"=="16" set "UNSUPPORTED=1"
  echo(!HYPER! | findstr /c:"3" >nul || set "UNSUPPORTED=1"
  if "!UNSUPPORTED!"=="1" (
    echo [X] Apply заблокирован: профиль рассчитан на Xiaomi 14T (corot) / HyperOS 3 / Android 16.
    echo     Проверьте registry/packages.tsv и повторите с --allow-unsupported-device на свой риск.
    exit /b 3
  )
)
if "%ALLOW_UNSUPPORTED%"=="1" echo [!] ВНИМАНИЕ: профиль применяется на непроверенном устройстве по явному запросу.

call :TIMESTAMP
set "SNAP=snapshots\%TS%"
mkdir "%SNAP%" >nul 2>&1
copy /y "%DIAG%\packages_before.txt" "%SNAP%\packages_before.txt" >nul
copy /y "%DIAG%\props.txt"           "%SNAP%\props.txt"           >nul
if exist "%SNAP%\state.tsv" del "%SNAP%\state.tsv" >nul
if exist "%SNAP%\settings_before.txt" del "%SNAP%\settings_before.txt" >nul
if exist "%SNAP%\appops_before.txt" del "%SNAP%\appops_before.txt" >nul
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
set /a CU=0 & set /a CD=0 & set /a CS=0
for /f "usebackq eol=# tokens=1,2,3 delims=|" %%a in ("%REG%") do (
  call :ISCRIT "%%a"
  if "!CRIT!"=="1" (
    echo [!] Защищено critical: %%a
    set /a CS+=1
  ) else (
    findstr /x /c:"package:%%a" "%DIAG%\packages_before.txt" >nul 2>&1
    if errorlevel 1 (
      findstr /x /c:"%%a" "%DIAG%\packages_plain.txt" >nul 2>&1
      if errorlevel 1 ( echo [·] %%a - не установлен & set /a CS+=1 )
    )
    if not errorlevel 1 call :DEBLOAT "%%a" "%%b"
  )
)
echo [OK] Удалено: !CU! · Отключено/ограничено: !CD! · Пропущено: !CS!

REM ─────────────── [4/6] appops + freezer ───────────────
echo.
echo [4/6] Ограничение фоновой активности...
for /f "usebackq eol=# tokens=1,2 delims=|" %%a in ("%REG%") do (
  if not "%%b"=="critical" (
    call :ISCRIT "%%a"
    if "!CRIT!"=="0" (
      call :APPOPS "%%a" "RUN_IN_BACKGROUND" "ignore"
      call :APPOPS "%%a" "RUN_ANY_IN_BACKGROUND" "ignore"
    )
  )
)
call :GETSET "global" "cached_apps_freezer"
echo [·] Зонд freezer: cached_apps_freezer='!VAL!' ^(device_config см. %DIAG%\freezer_probe.txt^)
if "%DRY%"=="0" call :SETVAL "global" "cached_apps_freezer" "enabled"

REM ─────────────── [5/6] DNS / анимации / кэш ───────────────
echo.
echo [5/6] DNS / GPU-CPU tweaks / кэш...
if "%DRY%"=="0" (
  if defined DNS (
    call :SETVAL "global" "private_dns_mode" "hostname"
    call :SETVAL "global" "private_dns_specifier" "%DNS%"
  ) else (
    echo [·] Private DNS не меняется.
  )
  call :SETVAL "global" "animator_duration_scale" "0.5"
  call :SETVAL "global" "window_animation_scale" "0.5"
  call :SETVAL "global" "transition_animation_scale" "0.5"
  call :SH "pm trim-caches 999999999"
  echo [·] trim-caches: !OUT!
  echo [·] disable_hw_overlay не трогаем ^(opt-in в Bash: --force-overlay-disable^)
) else echo [dry] DNS=%DNS%, анимации=0.5, freezer, trim-caches

REM ─────────────── [6/6] Сводка ───────────────
echo.
echo [6/6] Сводка
echo   Режим        : Windows ADB ^(exec-out^)
echo   Удалено      : !CU!
echo   Отключено    : !CD!
echo   Пропущено    : !CS!
if defined DNS (set "DNS_LABEL=%DNS%") else set "DNS_LABEL=без изменений"
echo   DNS          : !DNS_LABEL!
echo [OK] Снимок: %CD%\%SNAP%
echo   Команда отката:
echo     optimize.cmd restore %SNAP%
echo.
echo [!] Рекомендуется перезагрузка и проверка: звонки, SMS, Bluetooth, Wi-Fi, камера, уведомления.
exit /b 0

REM ═══════════════════ Подпрограммы ═══════════════════

:SH
REM %~1 = команда устройства; результат в OUT (exec-out, без CRLF)
set "OUT="
for /f "delims=" %%o in ('%ADB% %SER% exec-out "%~1" 2^>^&1') do set "OUT=!OUT!%%o "
set "OUT=!OUT:~0,-1!"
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
if /i "%~2"=="disable_only" goto :dis
call :SH "pm uninstall -k --user 0 %~1"
echo !OUT! | findstr /i /c:"Success" >nul
if not errorlevel 1 (
  >>"%SNAP%\state.tsv" echo uninstalled^|%~1
  echo [OK] uninstall -k --user 0: %~1
  set /a CU+=1 & exit /b 0
)
echo [!] uninstall %~1: !OUT!
echo !OUT! | findstr /i /c:"DELETE_FAILED" >nul
if errorlevel 1 ( set /a CS+=1 & exit /b 0 )
:dis
call :SH "pm disable-user --user 0 %~1"
echo !OUT! | findstr /i /c:"disabled" /c:"Success" >nul
if not errorlevel 1 (
  >>"%SNAP%\state.tsv" echo disabled^|%~1
  echo [OK] disabled-user: %~1
  set /a CD+=1 & exit /b 0
)
echo [!] disable-user %~1: !OUT! → fallback appops
call :APPOPS "%~1" "RUN_IN_BACKGROUND" "ignore"
call :APPOPS "%~1" "RUN_ANY_IN_BACKGROUND" "ignore"
set /a CD+=1
exit /b 0

:APPOPS
REM %~1 pkg, %~2 op, %~3 mode; исходное значение фиксируем ДО изменения
if "%DRY%"=="1" exit /b 0
set "SAVE_OLD=1"
if exist "%SNAP%\appops_before.txt" (
  findstr /l /b /i /c:"%~1|%~2|" "%SNAP%\appops_before.txt" >nul 2>&1
  if not errorlevel 1 set "SAVE_OLD=0"
)
if "!SAVE_OLD!"=="1" (
  call :SH "appops get %~1 %~2"
  set "OLD=!OUT!"
  for /f "tokens=2 delims=:;" %%m in ("!OLD!") do set "OLD=%%m"
  set "OLD=!OLD: =!"
  if not defined OLD set "OLD=__DEFAULT__"
  >>"%SNAP%\appops_before.txt" echo %~1^|%~2^|!OLD!
)
call :SH "appops set %~1 %~2 %~3"
>>"%SNAP%\state.tsv" echo appops^|%~1^|%~2
exit /b 0

:GETSET
call :SH "settings get %~1 %~2"
set "VAL=!OUT!"
if /i "!VAL!"=="null" set "VAL=__NULL__"
if not defined VAL set "VAL=__NULL__"
exit /b 0

:SETVAL
call :GETSET "%~1" "%~2"
>>"%SNAP%\settings_before.txt" echo %~1^|%~2^|!VAL!
call :SH "settings put %~1 %~2 %~3"
echo [·] settings put %~1 %~2 = %~3 ^(было !VAL!^)
>>"%SNAP%\state.tsv" echo setting^|%~1^|%~2
exit /b 0

:RESTORE
REM %~1 = каталог снимка
set "D=%~1"
if exist "%D%\state.tsv" (
  for /f "usebackq eol=# tokens=1,2,3 delims=|" %%a in ("%D%\state.tsv") do (
    if /i "%%a"=="uninstalled" (
      echo [·] pm install-existing --user 0 %%b
      call :SH "pm install-existing --user 0 %%b"
      call :SH "pm enable --user 0 %%b"
    )
    if /i "%%a"=="disabled" ( echo [·] pm enable --user 0 %%b & call :SH "pm enable --user 0 %%b" )
  )
)
if exist "%D%\appops_before.txt" (
  for /f "usebackq eol=# tokens=1,2,3 delims=|" %%a in ("%D%\appops_before.txt") do (
    set "OLD=%%c"
    if /i "!OLD!"=="__DEFAULT__" set "OLD=default"
    echo [·] appops set %%a %%b = !OLD!
    call :SH "appops set %%a %%b !OLD!"
  )
)
if exist "%D%\settings_before.txt" (
  for /f "usebackq eol=# tokens=1,2,3 delims=|" %%a in ("%D%\settings_before.txt") do (
    set "OLD=%%c"
    if /i "!OLD!"=="__NULL__" (
      echo [·] settings delete %%a %%b
      call :SH "settings delete %%a %%b"
    ) else (
      echo [·] settings put %%a %%b = !OLD! ^(исходное^)
      call :SH "settings put %%a %%b !OLD!"
    )
  )
)
echo [OK] Откат завершён.
exit /b 0