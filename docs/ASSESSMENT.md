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
