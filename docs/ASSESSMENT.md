# Diagnostic assessment and history

## Purpose

The assessment is a rough indicator of the device's current operating condition. It is not a universal "optimization percentage", a hardware-health certification, or a controlled performance benchmark. Different chipsets, kernels and workloads expose different metrics, so the score is deliberately limited to a small set of fields with explicit coverage.

The diagnose command is read-only. It does not kill processes, clear caches, change AppOps, alter settings or run storage writes.

## Score inputs

The score is a weighted average over metrics that were actually read. Missing values are excluded from both the total and the denominator.

| Input | Weight | Scoring bands |
|---|---:|---|
| Battery full-charge capacity / design capacity | 10 | >=90%: 100; >=80%: 80; >=70%: 55; below 70%: 25 |
| Battery temperature | 10 | <=35 C: 100; <=40 C: 80; <=45 C: 55; above 45 C: 25 |
| Android thermal status | 20 | 0: 100; 1: 90; 2: 70; 3: 45; 4: 25; 5–6: 5 |
| Memory PSI full avg10 | 20 | <=0.1: 100; <=1: 80; <=5: 55; above 5: 25 |
| 1-minute load average divided by logical CPU cores | 20 | <=0.5: 100; <=1: 80; <=2: 55; above 2: 30 |
| /data partition usage | 20 | <=80%: 100; <=90%: 80; <=95%: 55; above 95%: 25 |

The total available weight is 100. Data coverage is the sum of weights for metrics present in that run. For example, a score of 100/100 with coverage 20/100 means only one low-pressure metric was readable; confidence is low. It must not be interpreted like a fully measured 100/100 result.

These thresholds are initial heuristics, not Xiaomi-certified limits. Battery cycle count, process count, installed package count, free RAM, instantaneous CPU load and raw NAND lifetime descriptors are shown or saved when available, but are not independently treated as faults in the score. Android's RAM cache is intentional, and a high process count is not by itself evidence of a problem.

## History

Each successful read-only assessment appends one row to diagnostics/history.csv. diagnostics/history_summary.txt reports the number of observations and mean / minimum / maximum for each numeric metric.

History is useful for observing repeated measurements under broadly similar conditions. It is not a controlled benchmark: temperature, charging state, foreground workload, network activity and background jobs can change between runs. For a meaningful before/after comparison, record the same workload, charging state, ambient conditions and measurement procedure.

The CSV is local diagnostic data and may contain device-specific information. Review it before sharing.

## Raw diagnostic files

- battery.txt: Android battery service state.
- battery_sysfs.txt: readable fields under /sys/class/power_supply/battery, such as temperature, cycle count and full/design charge.
- battery_drain.txt: Android batterystats estimated power-use output. It is a framework estimate, not a direct power-meter measurement.
- meminfo.txt, pressure_memory.txt: RAM and memory-pressure information, when exposed.
- cpu_summary.txt, cpuinfo.txt, top.txt, processes.txt: load average, logical core count, CPU usage by processes and process snapshots.
- thermalservice.txt, thermal_zones.txt: Android thermal-service output and named kernel thermal zones. Kernel thermal sysfs temperatures are typically represented in millidegrees Celsius; service values may already be degrees Celsius.
- storage.txt, storage_health.txt: filesystem usage and readable eMMC / UFS lifetime descriptors.

ADB and Shizuku may not be permitted to read some sysfs fields. Root can expose additional values on some devices, but not every kernel provides every field. Unavailable data is displayed as unavailable and is never fabricated as zero.

## HyperOS labelling and apply compatibility

The script displays a HyperOS version only if all of these local markers pass:

- Android product brand is Xiaomi.
- ro.build.type is user.
- ro.build.tags is release-keys.
- ro.boot.verifiedbootstate is green.
- ro.build.fingerprint begins with Xiaomi/.
- ro.mi.os.version.name has an OS version prefix.

This is a conservative local marker check, not an online Xiaomi ROM-signature verification service. Android Verified Boot's green state indicates a locked verified boot chain rooted in the device's OEM trust root, but properties are still local observations, not remote attestation. If any marker is absent or different, the HyperOS label is left blank and default apply is blocked.

The default package profile additionally requires Xiaomi 14T (market name or model), codename degas, Android 16 and HyperOS 3. Other models require an explicit override and manual review of each action.


## Windows console summary and report files

The Windows CMD entry point prints a compact colour-coded summary at the end of `diagnose`, `apply` and `restore`. The console does not dump raw CPU process lists or the repeated-history table. Those remain available in `diagnostics/cpuinfo.txt`, `diagnostics/history_summary.txt` and the other raw files.

The Windows PowerShell report uses these weighted groups:

| Input | Weight | Scoring bands |
|---|---:|---|
| Battery full-charge capacity compared with design capacity; if unavailable, battery temperature alone | 20 (temperature-only fallback: 10) | Capacity: >=90%: 100; >=80%: 80; >=70%: 55; below 70%: 25. Temperature: <=35 C: 100; <=40 C: 80; <=45 C: 55; above 45 C: 25 |
| /data partition usage | 20 | <=80%: 100; <=90%: 80; <=95%: 55; above 95%: 25 |
| Memory availability, optionally constrained by PSI when exposed | 20 | Available RAM: >=30%: 100; >=20%: 80; >=10%: 55; below 10%: 25. PSI: <=0.1: 100; <=1: 80; <=5: 55; above 5: 25 |
| Android thermal status | 10 | 0: 100; 1: 90; 2: 70; 3: 45; 4: 25; 5–6: 5 |

The Windows score has a maximum measurable coverage of 70 points (or 60 when only battery temperature is available). Unavailable measurements are omitted from both score and coverage. Load average and installed package matches are shown as context only; neither is part of the score. Linux load average includes runnable and uninterruptible tasks and is not a percentage of CPU utilisation. Package matches are tied to the selected OEM profile and cannot establish that the phone has no other unwanted software. The root-cause contribution line divides observed weighted penalty points between broad categories; it is descriptive bookkeeping, not proof of the actual cause of slowdowns.

The Bash and Windows score implementations currently use different metric groups and weights. Their scores should therefore be treated as platform-specific snapshots, not compared numerically with one another. The Windows score labels are: 80–100 HEALTHY, 60–79 DEGRADED, 40–59 UNHEALTHY, 0–39 CRITICAL. Its confidence labels are based on coverage: below 45 LOW, 45–69 LIMITED, 70 or higher GOOD.

The Windows report classifies kernel thermal sysfs zones by sensor name and Android Thermal HAL temperature records by their own AIDL mType. It parses only Temperature{...} records as temperatures. The categories are reported separately: SKIN is the surface-temperature proxy, BATTERY is the battery sensor, and CPU/GPU/SoC/NPU/TPU are chip sensors. A high CPU value must not be presented as the phone's surface temperature. If no current sensor is explicitly classified as SKIN, the surface temperature is reported as unavailable.

Thermal HAL dumps can contain several sections. Current temperatures from HAL are used for current readings; Cached temperatures are displayed separately as last-known context and are excluded from the current sensor summary, history and health score. If a dump has no section headers, bare Temperature records remain supported as a legacy current-reading format. The parser does not mix CoolingDevice records into temperature readings: CoolingDevice mValue is a driver-specific throttle state, not degrees Celsius or a percentage. Its CoolingType enum is parsed separately. A nonzero state indicates a deeper throttle state than zero, but without the driver's maximum state it must not be converted into a percentage.

BatteryService is the primary source for the Windows battery-temperature score. A current Thermal HAL BATTERY reading is reported as a cross-check; a difference greater than 3.0 C raises a warning, but does not silently replace the BatteryService value. If BatteryService does not expose a valid temperature, the current HAL battery reading may be used as an explicitly labelled fallback. The 3.0 C comparison threshold is a diagnostic heuristic, not a vendor calibration specification.

Kernel trip-point thresholds and Thermal HAL static hot-throttling thresholds are shown separately. Both are configured limits, not temperatures observed during the current session. The Windows report uses Android 14+ AIDL Thermal HAL TemperatureType enum values for temperature mType and the AIDL CoolingType enum for CoolingDevice mType; where firmware exposes unknown or non-standard values it falls back to sensor/device names and preserves the raw dump for inspection. Android thermal status 0 means no current thermal throttling; it is not a claim that every chip sensor is cool.
