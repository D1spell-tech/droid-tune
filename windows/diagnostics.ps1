param(
    [Parameter(Mandatory = $true)]
    [string]$ReportDirectory
)
$ErrorActionPreference = 'Stop'
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8NoBom
$OutputEncoding = $Utf8NoBom

function Read-TextFile([string]$Name) {
    $Path = Join-Path $ReportDirectory $Name
    if (Test-Path -LiteralPath $Path) { return [System.IO.File]::ReadAllText($Path) }
    return ''
}
function Read-DumpValue([string]$FileName, [string]$Key) {
    $Pattern = '(?im)^\s*' + [regex]::Escape($Key) + '\s*:\s*(.*?)\s*$'
    $Match = [regex]::Match((Read-TextFile $FileName), $Pattern)
    if ($Match.Success) { return $Match.Groups[1].Value.Trim() }
    return $null
}
function Read-KeyValue([string]$FileName, [string]$Key) {
    $Pattern = '(?im)^' + [regex]::Escape($Key) + '=(.*?)\s*$'
    $Match = [regex]::Match((Read-TextFile $FileName), $Pattern)
    if ($Match.Success) { return $Match.Groups[1].Value.Trim() }
    return $null
}
function Parse-Number([object]$Value) {
    if ($null -eq $Value -or [string]::IsNullOrWhiteSpace([string]$Value)) { return $null }
    $Number = 0.0
    if ([double]::TryParse([string]$Value, [Globalization.NumberStyles]::Float,
        [Globalization.CultureInfo]::InvariantCulture, [ref]$Number)) { return $Number }
    return $null
}
function Get-TemperatureC([object]$RawValue) {
    $Value = Parse-Number $RawValue
    if ($null -eq $Value) { return $null }
    if ($Value -gt 200 -or $Value -lt -200) { $Value = $Value / 1000.0 }
    if ($Value -le 0 -or $Value -ge 200) { return $null }
    return [math]::Round($Value, 1)
}
function Format-Number([object]$Value, [int]$Digits = 1) {
    if ($null -eq $Value) { return 'unavailable' }
    return ([double]$Value).ToString("F$Digits", [Globalization.CultureInfo]::InvariantCulture)
}
function Get-ScoreLabel([double]$Score) {
    if ($Score -ge 80) { return 'HEALTHY' }
    if ($Score -ge 60) { return 'DEGRADED' }
    if ($Score -ge 40) { return 'UNHEALTHY' }
    return 'CRITICAL'
}

$BatteryLevel = Parse-Number (Read-DumpValue 'battery.txt' 'level')
$BatteryTempRaw = Parse-Number (Read-DumpValue 'battery.txt' 'temperature')
$BatteryTemp = $null
if ($null -ne $BatteryTempRaw -and $BatteryTempRaw -gt 0) { $BatteryTemp = [math]::Round($BatteryTempRaw / 10.0, 1) }
$BatteryHealth = Read-DumpValue 'battery.txt' 'health'
$BatteryStatus = Read-DumpValue 'battery.txt' 'status'
$CycleCount = Read-KeyValue 'battery_sysfs.txt' 'cycle_count'
$ChargeFull = Parse-Number (Read-KeyValue 'battery_sysfs.txt' 'charge_full')
$ChargeDesign = Parse-Number (Read-KeyValue 'battery_sysfs.txt' 'charge_full_design')
$CapacityHealth = $null
if ($null -ne $ChargeFull -and $null -ne $ChargeDesign -and $ChargeFull -gt 0 -and $ChargeDesign -gt 0) {
    $CapacityHealth = [math]::Round(($ChargeFull / $ChargeDesign) * 100.0, 1)
}

$ThermalText = Read-TextFile 'thermalservice.txt'
$ThermalStatus = $null
$ThermalMatch = [regex]::Match($ThermalText, '(?im)(?:Thermal Status|mStatus)\D*([0-6])')
if ($ThermalMatch.Success) { $ThermalStatus = [int]$ThermalMatch.Groups[1].Value }

$ThermalZones = @()
foreach ($Line in ((Read-TextFile 'thermal_zones.txt') -split '\r?\n')) {
    if ([string]::IsNullOrWhiteSpace($Line)) { continue }
    $Parts = $Line -split '[,|]', 3
    if ($Parts.Count -lt 3) { continue }
    $TempC = Get-TemperatureC $Parts[2]
    if ($null -ne $TempC) {
        $ThermalZones += [pscustomobject]@{ Path = $Parts[0]; Name = $Parts[1]; TempC = $TempC }
    }
}
# Some Xiaomi kernels restrict thermal sysfs to root but expose the same live sensors
# through dumpsys thermalservice. Use it as a fallback, not as a second data source.
if ($ThermalZones.Count -eq 0) {
    foreach ($ThermalLine in ($ThermalText -split '\r?\n')) {
        $Match = [regex]::Match($ThermalLine, 'mValue=([0-9]+(?:\.[0-9]+)?).*?mName=([^,}\s]+)')
        if (-not $Match.Success) {
            $Match = [regex]::Match($ThermalLine, 'mName=([^,}\s]+).*?mValue=([0-9]+(?:\.[0-9]+)?)')
            if ($Match.Success) {
                $SensorName = $Match.Groups[1].Value
                $RawTemperature = $Match.Groups[2].Value
            } else { continue }
        } else {
            $RawTemperature = $Match.Groups[1].Value
            $SensorName = $Match.Groups[2].Value
        }
        $TempC = Get-TemperatureC $RawTemperature
        if ($null -ne $TempC) {
            $ThermalZones += [pscustomobject]@{
                Path = 'thermalservice'
                Name = $SensorName
                TempC = $TempC
            }
        }
    }
}
$Hottest = $null
if ($ThermalZones.Count -gt 0) { $Hottest = $ThermalZones | Sort-Object TempC -Descending | Select-Object -First 1 }

$TripPoints = @()
foreach ($Line in ((Read-TextFile 'thermal_trip_points.txt') -split '\r?\n')) {
    if ([string]::IsNullOrWhiteSpace($Line)) { continue }
    $Parts = $Line -split ',', 5
    if ($Parts.Count -lt 4) { continue }
    $TempC = Get-TemperatureC $Parts[3]
    if ($null -ne $TempC) {
        $TripType = if ($Parts.Count -ge 5) { $Parts[4] } else { 'unknown' }
        $TripPoints += [pscustomobject]@{ Path = $Parts[0]; Name = $Parts[1]; Index = $Parts[2]; TempC = $TempC; Type = $TripType }
    }
}
$HighestTripPoint = $null
if ($TripPoints.Count -gt 0) { $HighestTripPoint = $TripPoints | Sort-Object TempC -Descending | Select-Object -First 1 }

$MemTotal = $null
$MemAvailable = $null
foreach ($Line in ((Read-TextFile 'meminfo.txt') -split '\r?\n')) {
    if ($Line -match '^MemTotal:\s+(\d+)') { $MemTotal = [double]$Matches[1] }
    if ($Line -match '^MemAvailable:\s+(\d+)') { $MemAvailable = [double]$Matches[1] }
}
$MemAvailablePct = $null
if ($null -ne $MemTotal -and $MemTotal -gt 0 -and $null -ne $MemAvailable) {
    $MemAvailablePct = [math]::Round(($MemAvailable / $MemTotal) * 100.0, 1)
}
$PsiFull = $null
$PsiMatch = [regex]::Match((Read-TextFile 'pressure_memory.txt'), '(?im)^full\s+.*?avg10=([0-9.]+)')
if ($PsiMatch.Success) { $PsiFull = Parse-Number $PsiMatch.Groups[1].Value }

$CpuSummary = Read-TextFile 'cpu_summary.txt'
$LoadAvg = $null
$Cores = $null
$CpuLines = $CpuSummary -split '\r?\n'
if ($CpuLines.Count -gt 0 -and $CpuLines[0] -match '^\s*([0-9]+(?:\.[0-9]+)?)') { $LoadAvg = Parse-Number $Matches[1] }
if ($CpuSummary -match '(?im)^cores=(\d+)') { $Cores = [int]$Matches[1] }
$LoadPerCore = $null
if ($null -ne $LoadAvg -and $null -ne $Cores -and $Cores -gt 0) { $LoadPerCore = [math]::Round($LoadAvg / $Cores, 3) }

$StoragePct = $null
foreach ($Line in ((Read-TextFile 'storage.txt') -split '\r?\n')) {
    $UseMatch = [regex]::Match($Line, '(\d+)%')
    if ($UseMatch.Success) { $StoragePct = [double]$UseMatch.Groups[1].Value; break }
}
$StorageHealthText = Read-TextFile 'storage_health.txt'
$RootDiagnosticsText = Read-TextFile 'root_diagnostics.txt'
$RootAvailable = (Read-KeyValue 'props.txt' 'root_available') -eq '1'
$CpuTopLines = @((Read-TextFile 'cpuinfo.txt') -split '\r?\n' | Where-Object { $_ } | Select-Object -First 12)

$BloatCount = $null
$RecommendationsPath = Join-Path $ReportDirectory 'recommendations.txt'
if (Test-Path -LiteralPath $RecommendationsPath) {
    $RecommendationLines = (Read-TextFile 'recommendations.txt') -split '\r?\n'
    $BloatCount = @($RecommendationLines | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and $_ -notmatch '^\s*#' }).Count
}
$CatalogCount = $null
$RepositoryRoot = Split-Path -Parent $ReportDirectory
$RegistryPath = Join-Path $RepositoryRoot 'registry/packages.tsv'
if (Test-Path -LiteralPath $RegistryPath) {
    $CatalogCount = @([System.IO.File]::ReadAllLines($RegistryPath) | Where-Object { $_ -and $_ -notmatch '^\s*#' }).Count
}

# Available metrics only contribute to the weighted score and its coverage.
$CategoryScores = [ordered]@{}
$CategoryWeights = [ordered]@{}
if ($null -ne $CapacityHealth) {
    $BatteryScore = if ($CapacityHealth -ge 90) { 100 } elseif ($CapacityHealth -ge 80) { 80 } elseif ($CapacityHealth -ge 70) { 55 } else { 25 }
    if ($null -ne $BatteryTemp) {
        $TemperatureScore = if ($BatteryTemp -le 35) { 100 } elseif ($BatteryTemp -le 40) { 80 } elseif ($BatteryTemp -le 45) { 55 } else { 25 }
        $BatteryScore = [math]::Min($BatteryScore, $TemperatureScore)
    }
    $CategoryScores['Battery and capacity'] = [double]$BatteryScore
    $CategoryWeights['Battery and capacity'] = 20
} elseif ($null -ne $BatteryTemp) {
    $BatteryTempScore = if ($BatteryTemp -le 35) { 100 } elseif ($BatteryTemp -le 40) { 80 } elseif ($BatteryTemp -le 45) { 55 } else { 25 }
    $CategoryScores['Battery temperature'] = [double]$BatteryTempScore
    $CategoryWeights['Battery temperature'] = 10
}
if ($null -ne $StoragePct) {
    $StorageScore = if ($StoragePct -le 80) { 100 } elseif ($StoragePct -le 90) { 80 } elseif ($StoragePct -le 95) { 55 } else { 25 }
    $CategoryScores['Storage'] = [double]$StorageScore
    $CategoryWeights['Storage'] = 20
}
if ($null -ne $MemAvailablePct) {
    $MemoryScore = if ($MemAvailablePct -ge 30) { 100 } elseif ($MemAvailablePct -ge 20) { 80 } elseif ($MemAvailablePct -ge 10) { 55 } else { 25 }
    if ($null -ne $PsiFull) {
        $PsiScore = if ($PsiFull -le 0.1) { 100 } elseif ($PsiFull -le 1) { 80 } elseif ($PsiFull -le 5) { 55 } else { 25 }
        $MemoryScore = [math]::Min($MemoryScore, $PsiScore)
    }
    $CategoryScores['Memory'] = [double]$MemoryScore
    $CategoryWeights['Memory'] = 20
} elseif ($null -ne $PsiFull) {
    $PsiScore = if ($PsiFull -le 0.1) { 100 } elseif ($PsiFull -le 1) { 80 } elseif ($PsiFull -le 5) { 55 } else { 25 }
    $CategoryScores['Memory pressure'] = [double]$PsiScore
    $CategoryWeights['Memory pressure'] = 10
}
if ($null -ne $LoadPerCore) {
    $CpuScore = if ($LoadPerCore -le 0.5) { 100 } elseif ($LoadPerCore -le 1) { 80 } elseif ($LoadPerCore -le 2) { 55 } else { 30 }
    $CategoryScores['CPU load'] = [double]$CpuScore
    $CategoryWeights['CPU load'] = 15
}
if ($null -ne $BloatCount) {
    $BloatScore = if ($BloatCount -eq 0) { 100 } elseif ($BloatCount -le 3) { 85 } elseif ($BloatCount -le 8) { 65 } elseif ($BloatCount -le 15) { 45 } else { 20 }
    $CategoryScores['Installed package candidates'] = [double]$BloatScore
    $CategoryWeights['Installed package candidates'] = 15
}
if ($null -ne $ThermalStatus -and $ThermalStatus -ge 0 -and $ThermalStatus -le 6) {
    $ThermalScore = switch ($ThermalStatus) { 0 { 100 } 1 { 90 } 2 { 70 } 3 { 45 } 4 { 25 } default { 5 } }
    $CategoryScores['Android thermal status'] = [double]$ThermalScore
    $CategoryWeights['Android thermal status'] = 10
}

$Coverage = 0
$WeightedTotal = 0.0
foreach ($Key in $CategoryScores.Keys) {
    $Weight = [int]$CategoryWeights[$Key]
    $Coverage += $Weight
    $WeightedTotal += ([double]$CategoryScores[$Key] * $Weight)
}
$OverallScore = $null
if ($Coverage -gt 0) { $OverallScore = [math]::Round($WeightedTotal / $Coverage) }

# Penalty shares are descriptive attribution, not proof of a performance cause.
$CausePenalty = [ordered]@{ Hardware = 0.0; Software = 0.0; Thermal = 0.0 }
foreach ($Key in $CategoryScores.Keys) {
    $Penalty = (100.0 - [double]$CategoryScores[$Key]) * [int]$CategoryWeights[$Key] / 100.0
    if ($Key -eq 'Storage') {
        $CausePenalty['Hardware'] += $Penalty
    } elseif ($Key -like 'Memory*' -and $null -ne $MemTotal -and $MemTotal -lt 4194304) {
        $CausePenalty['Hardware'] += $Penalty
    } elseif ($Key -like 'Memory*' -or $Key -eq 'CPU load' -or $Key -eq 'Installed package candidates') {
        $CausePenalty['Software'] += $Penalty
    } else {
        $CausePenalty['Thermal'] += $Penalty
    }
}
$TotalPenalty = ($CausePenalty.Values | Measure-Object -Sum).Sum
if ($null -eq $TotalPenalty) { $TotalPenalty = 0.0 }

$HistoryPath = Join-Path $ReportDirectory 'history.csv'
$HistoryHeader = 'timestamp,score,coverage,battery_temp_c,battery_capacity_pct,battery_cycles,thermal_status,max_current_temp_c,max_current_sensor,trip_threshold_max_c,mem_available_pct,psi_full_avg10,load_per_core,data_used_pct,bloat_count'
$LegacyArchive = $null
if (Test-Path -LiteralPath $HistoryPath) {
    $ExistingHistoryLines = [System.IO.File]::ReadAllLines($HistoryPath, [System.Text.Encoding]::UTF8)
    $ExistingHeader = if ($ExistingHistoryLines.Count -gt 0) { $ExistingHistoryLines[0] } else { '' }
    if ($ExistingHeader -ne $HistoryHeader) {
        $LegacyArchive = Join-Path $ReportDirectory 'history_legacy.csv'
        if (Test-Path -LiteralPath $LegacyArchive) {
            $Stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
            $LegacyArchive = Join-Path $ReportDirectory "history_legacy-$Stamp.csv"
        }
        Move-Item -LiteralPath $HistoryPath -Destination $LegacyArchive
    }
}
if (-not (Test-Path -LiteralPath $HistoryPath)) {
    [System.IO.File]::WriteAllText($HistoryPath, $HistoryHeader + [Environment]::NewLine, $Utf8NoBom)
}
$MaxCurrentTemp = $null
$MaxCurrentSensor = $null
if ($null -ne $Hottest) { $MaxCurrentTemp = $Hottest.TempC; $MaxCurrentSensor = $Hottest.Name }
$TripMax = $null
if ($null -ne $HighestTripPoint) { $TripMax = $HighestTripPoint.TempC }

function Csv-Field([object]$Value) {
    if ($null -eq $Value) { return '' }
    $TextValue = [string]$Value
    if ($TextValue.Contains('"')) { $TextValue = $TextValue.Replace('"', '""') }
    if ($TextValue.Contains(',') -or $TextValue.Contains('"')) { return '"' + $TextValue + '"' }
    return $TextValue
}
$HistoryTimestamp = Get-Date -Format 'yyyy-MM-ddTHH:mm:sszzz'
$HistoryFields = @(
    $HistoryTimestamp, $OverallScore, $Coverage, $BatteryTemp, $CapacityHealth,
    (Parse-Number $CycleCount), $ThermalStatus, $MaxCurrentTemp, $MaxCurrentSensor,
    $TripMax, $MemAvailablePct, $PsiFull, $LoadPerCore, $StoragePct, $BloatCount
)
$CsvLine = (($HistoryFields | ForEach-Object { Csv-Field $_ }) -join ',') + [Environment]::NewLine
[System.IO.File]::AppendAllText($HistoryPath, $CsvLine, $Utf8NoBom)

$HistoryRows = @(Import-Csv -LiteralPath $HistoryPath)
$HistoricalTemps = @(
    foreach ($HistoryRow in $HistoryRows) {
        $Value = Parse-Number $HistoryRow.max_current_temp_c
        if ($null -ne $Value) { $Value }
    }
)
$HistoricalMax = $null
if ($HistoricalTemps.Count -gt 0) { $HistoricalMax = ($HistoricalTemps | Measure-Object -Maximum).Maximum }

$Lines = [System.Collections.Generic.List[string]]::new()
$Lines.Add('SYSTEM CONDITION ASSESSMENT - heuristic snapshot, not a benchmark')
$Lines.Add('')
$Lines.Add("Battery level: $(if ($null -ne $BatteryLevel) { "$BatteryLevel%" } else { 'unavailable' })")
$Lines.Add("Battery temperature: $(if ($null -ne $BatteryTemp) { "$(Format-Number $BatteryTemp) C" } else { 'unavailable' })")
$Lines.Add("Battery health status (Android): $(if ($null -ne $BatteryHealth) { $BatteryHealth } else { 'unavailable' })")
$Lines.Add("Battery status: $(if ($null -ne $BatteryStatus) { $BatteryStatus } else { 'unavailable' })")
$Lines.Add("Cycle count: $(if ($null -ne $CycleCount) { $CycleCount } else { 'unavailable' })")
$Lines.Add("Estimated capacity vs design: $(if ($null -ne $CapacityHealth) { "$(Format-Number $CapacityHealth)%" } else { 'unavailable' })")
$Lines.Add('')
$Lines.Add("Readable thermal zones: $($ThermalZones.Count)")
if ($null -ne $Hottest) {
    $Lines.Add("Highest current sensor: $($Hottest.Name) $(Format-Number $Hottest.TempC) C")
} else { $Lines.Add('Highest current sensor: unavailable') }
$Lines.Add("Highest observed current-sensor maximum: $(if ($null -ne $HistoricalMax) { "$(Format-Number $HistoricalMax) C" } else { 'unavailable' })")
if ($null -ne $HighestTripPoint) {
    $Lines.Add("Highest exposed trip threshold: $($HighestTripPoint.Name) $(Format-Number $HighestTripPoint.TempC) C (type: $($HighestTripPoint.Type))")
} else { $Lines.Add('Highest exposed trip threshold: unavailable') }
foreach ($Zone in ($ThermalZones | Sort-Object TempC -Descending | Select-Object -First 12)) {
    $Lines.Add(("  {0}: {1} C" -f $Zone.Name, (Format-Number $Zone.TempC)))
}
$Lines.Add("Android thermal status (0=none, 6=shutdown): $(if ($null -ne $ThermalStatus) { $ThermalStatus } else { 'unavailable' })")
$Lines.Add('')
if ($null -ne $MemTotal -and $null -ne $MemAvailable) {
    $Lines.Add("RAM total / available: $([math]::Round($MemTotal / 1024)) / $([math]::Round($MemAvailable / 1024)) MB")
    $Lines.Add("MemAvailable: $(Format-Number $MemAvailablePct)% of total")
} else { $Lines.Add('RAM: unavailable') }
$Lines.Add("Memory PSI full avg10: $(if ($null -ne $PsiFull) { "$(Format-Number $PsiFull)%" } else { 'unavailable' })")
$Lines.Add("CPU load average (1 min): $(if ($null -ne $LoadAvg) { Format-Number $LoadAvg 2 } else { 'unavailable' })")
$Lines.Add("Logical CPU cores: $(if ($null -ne $Cores) { $Cores } else { 'unavailable' })")
$Lines.Add("Load average per core: $(if ($null -ne $LoadPerCore) { Format-Number $LoadPerCore 3 } else { 'unavailable' })")
$Lines.Add("Data partition usage: $(if ($null -ne $StoragePct) { "$(Format-Number $StoragePct)%" } else { 'unavailable' })")
$Lines.Add("Installed package candidates for review: $(if ($null -ne $BloatCount -and $null -ne $CatalogCount) { "$BloatCount / $CatalogCount" } elseif ($null -ne $BloatCount) { $BloatCount } else { 'unavailable' })")
if (-not [string]::IsNullOrWhiteSpace($StorageHealthText)) {
    $Lines.Add('Readable storage health descriptors (raw):')
    foreach ($Descriptor in ($StorageHealthText -split '\r?\n' | Where-Object { $_ -and $_ -notmatch 'Permission denied|No such file' } | Select-Object -First 12)) { $Lines.Add($Descriptor) }
} else { $Lines.Add('Storage health descriptors: unavailable or restricted') }
$Lines.Add("Root access: $(if ($RootAvailable) { 'available - read-only probes collected' } else { 'not available - standard ADB diagnostics only' })")
if (-not [string]::IsNullOrWhiteSpace($RootDiagnosticsText)) {
    $Lines.Add('Root-only read-only descriptors:')
    foreach ($Descriptor in ($RootDiagnosticsText -split '\r?\n' | Where-Object { $_ } | Select-Object -First 20)) { $Lines.Add($Descriptor) }
}
$Lines.Add('')
$Lines.Add('HEALTH SCORE BREAKDOWN')
foreach ($Key in $CategoryScores.Keys) {
    $Lines.Add(("{0}: {1}/100 (weight {2})" -f $Key, [math]::Round($CategoryScores[$Key]), $CategoryWeights[$Key]))
}
if ($null -eq $OverallScore) {
    $Lines.Add('OVERALL HEALTH: unavailable (not enough readable metrics)')
    $Lines.Add("DATA COVERAGE: $Coverage/100")
    $Lines.Add('CONFIDENCE: LOW')
} else {
    $Lines.Add("OVERALL HEALTH: $OverallScore/100 ($(Get-ScoreLabel $OverallScore))")
    $Lines.Add("DATA COVERAGE: $Coverage/100 weighted points")
    if ($Coverage -lt 45) { $Lines.Add('CONFIDENCE: LOW - too many metrics are unavailable.') }
    elseif ($Coverage -lt 70) { $Lines.Add('CONFIDENCE: LIMITED - interpret this as a rough snapshot.') }
    else { $Lines.Add('CONFIDENCE: GOOD - still a heuristic, not a health certification.') }
}
$Lines.Add('')
$Lines.Add('ROOT-CAUSE CONTRIBUTION (shares of observed score penalties; not causal proof)')
if ($TotalPenalty -gt 0) {
    foreach ($Cause in $CausePenalty.Keys) {
        $Share = [math]::Round(($CausePenalty[$Cause] / $TotalPenalty) * 100.0)
        $Lines.Add(("{0}: {1}%" -f $Cause, $Share))
    }
} else { $Lines.Add('No observed score penalties in the available metrics.') }
$Lines.Add('')
$Lines.Add('Interpretation limits:')
$Lines.Add('- RAM occupancy and process count are not, by themselves, proof of a problem.')
$Lines.Add('- Thermal sensor names and trip thresholds are hardware-specific.')
$Lines.Add('- Trip thresholds are configured kernel limits, not temperatures observed in this session.')
$Lines.Add('- Missing metrics are excluded from coverage; they are not automatically treated as faults.')
$Lines.Add('- This score describes a snapshot; it does not prove optimization or speed.')

$Report = $Lines -join [Environment]::NewLine
$OutputPath = Join-Path $ReportDirectory 'assessment.txt'
[System.IO.File]::WriteAllText($OutputPath, $Report + [Environment]::NewLine, $Utf8NoBom)

$HistorySummary = [System.Collections.Generic.List[string]]::new()
$HistorySummary.Add('READ-ONLY DIAGNOSTIC HISTORY')
$HistorySummary.Add("Observations: $($HistoryRows.Count)")
$HistoryMetrics = @(
    @{ Name = 'Battery temp C'; Property = 'battery_temp_c' },
    @{ Name = 'Battery capacity %'; Property = 'battery_capacity_pct' },
    @{ Name = 'Thermal status'; Property = 'thermal_status' },
    @{ Name = 'Highest current sensor C'; Property = 'max_current_temp_c' },
    @{ Name = 'Highest trip threshold C'; Property = 'trip_threshold_max_c' },
    @{ Name = 'RAM available %'; Property = 'mem_available_pct' },
    @{ Name = 'CPU load per core'; Property = 'load_per_core' },
    @{ Name = 'Data used %'; Property = 'data_used_pct' },
    @{ Name = 'Condition score'; Property = 'score' },
    @{ Name = 'Data coverage'; Property = 'coverage' }
)
foreach ($Metric in $HistoryMetrics) {
    $Values = [System.Collections.Generic.List[double]]::new()
    foreach ($HistoryRow in $HistoryRows) {
        $RawValue = $HistoryRow.PSObject.Properties[$Metric.Property].Value
        $Number = Parse-Number $RawValue
        if ($null -ne $Number) { $Values.Add($Number) }
    }
    if ($Values.Count -gt 0) {
        $Stats = $Values | Measure-Object -Average -Minimum -Maximum
        $HistorySummary.Add(("{0}: n={1} mean={2} min={3} max={4}" -f
            $Metric.Name, $Values.Count, (Format-Number $Stats.Average 2),
            (Format-Number $Stats.Minimum 2), (Format-Number $Stats.Maximum 2)))
    } else { $HistorySummary.Add("$($Metric.Name): unavailable") }
}
$HistorySummary.Add('These are repeated snapshots, not a controlled benchmark.')
if ($LegacyArchive) { $HistorySummary.Add("Previous history schema preserved as: $(Split-Path -Leaf $LegacyArchive)") }
$HistoryReport = $HistorySummary -join [Environment]::NewLine
$HistoryOutputPath = Join-Path $ReportDirectory 'history_summary.txt'
[System.IO.File]::WriteAllText($HistoryOutputPath, $HistoryReport + [Environment]::NewLine, $Utf8NoBom)

# The complete report and history remain on disk. Keep the console output compact.
$UseColor = [string]::IsNullOrEmpty($env:NO_COLOR)
function Write-SummaryLine([string]$Label, [string]$Value, [string]$Color = 'Gray') {
    $TextLine = "  {0,-20} {1}" -f ($Label + ':'), $Value
    if ($UseColor) { Write-Host $TextLine -ForegroundColor $Color }
    else { Write-Host $TextLine }
}

Write-Host ''
if ($UseColor) {
    Write-Host 'DROID TUNE  |  СВОДКА СОСТОЯНИЯ' -ForegroundColor Cyan
    Write-Host '────────────────────────────────────────────────────' -ForegroundColor DarkGray
} else {
    Write-Host 'DROID TUNE  |  СВОДКА СОСТОЯНИЯ'
    Write-Host '----------------------------------------------------'
}
$BatterySummary = if ($null -ne $BatteryLevel) { "$BatteryLevel%" } else { 'н/д' }
if ($null -ne $BatteryTemp) { $BatterySummary += " · $(Format-Number $BatteryTemp) C" }
$BatteryColor = if ($null -ne $BatteryTemp -and $BatteryTemp -gt 40) { 'Yellow' } else { 'Green' }
Write-SummaryLine 'Батарея' $BatterySummary $BatteryColor

if ($null -ne $Hottest) {
    Write-SummaryLine 'Термодатчик' "$($Hottest.Name) · $(Format-Number $Hottest.TempC) C" 'Green'
} else {
    Write-SummaryLine 'Термодатчики' 'нет доступных значений (ADB/sysfs)' 'Yellow'
}
$TripSummary = if ($null -ne $HighestTripPoint) { "$($HighestTripPoint.Name) · $(Format-Number $HighestTripPoint.TempC) C" } else { 'не доступны' }
Write-SummaryLine 'Thermal trip point' $TripSummary $(if ($null -ne $HighestTripPoint) { 'Gray' } else { 'DarkGray' })

if ($null -ne $ThermalStatus) {
    $ThermalTextLabel = switch ($ThermalStatus) { 0 { '0/6 · без thermal throttling' } 1 { '1/6 · лёгкий' } 2 { '2/6 · умеренный' } 3 { '3/6 · серьёзный' } 4 { '4/6 · критический' } default { "$ThermalStatus/6 · аварийный" } }
    $ThermalColor = if ($ThermalStatus -eq 0) { 'Green' } elseif ($ThermalStatus -le 2) { 'Yellow' } else { 'Red' }
    Write-SummaryLine 'Android thermal status' $ThermalTextLabel $ThermalColor
}
if ($null -ne $MemAvailablePct) { Write-SummaryLine 'Свободная RAM' "$(Format-Number $MemAvailablePct)% доступно" 'Green' }
if ($null -ne $StoragePct) { Write-SummaryLine 'Занято /data' "$(Format-Number $StoragePct)% " 'Gray' }
if ($null -ne $LoadPerCore) {
    $CpuColor = if ($LoadPerCore -le 1) { 'Green' } elseif ($LoadPerCore -le 2) { 'Yellow' } else { 'Red' }
    Write-SummaryLine 'CPU load / core' "$(Format-Number $LoadPerCore 3) · среднее за 1 мин" $CpuColor
}
if ($null -ne $BloatCount) {
    $PackagesText = if ($null -ne $CatalogCount) { "$BloatCount совпадений из $CatalogCount записей" } else { "$BloatCount совпадений из каталога" }
    Write-SummaryLine 'Пакеты из каталога' $PackagesText $(if ($BloatCount -eq 0) { 'Green' } else { 'Yellow' })
}
Write-SummaryLine 'Root' $(if ($RootAvailable) { 'доступен (read-only проверки)' } else { 'нет; обычный ADB-доступ' }) 'DarkGray'

Write-Host ''
if ($null -eq $OverallScore) {
    Write-Host 'OVERALL HEALTH: unavailable' -ForegroundColor Yellow
    Write-Host "DATA COVERAGE: $Coverage/100" -ForegroundColor Yellow
} else {
    $ScoreColor = if ($OverallScore -ge 80) { 'Green' } elseif ($OverallScore -ge 60) { 'Yellow' } else { 'Red' }
    Write-Host "OVERALL HEALTH: $OverallScore/100 ($(Get-ScoreLabel $OverallScore))" -ForegroundColor $ScoreColor
    $CoverageColor = if ($Coverage -ge 70) { 'Green' } elseif ($Coverage -ge 45) { 'Yellow' } else { 'Red' }
    Write-Host "DATA COVERAGE: $Coverage/100 weighted points" -ForegroundColor $CoverageColor
}
if ($TotalPenalty -gt 0) {
    $Shares = foreach ($Cause in $CausePenalty.Keys) {
        $Share = [math]::Round(($CausePenalty[$Cause] / $TotalPenalty) * 100.0)
        "$Cause $Share%"
    }
    Write-Host ("ROOT-CAUSE CONTRIBUTION: " + ($Shares -join '  |  ')) -ForegroundColor DarkGray
} else {
    Write-Host 'ROOT-CAUSE CONTRIBUTION: no observed penalties' -ForegroundColor Green
}
Write-Host ''
Write-Host "Полный отчёт: $OutputPath" -ForegroundColor Cyan
Write-Host "История: $HistoryOutputPath" -ForegroundColor DarkGray
Write-Host "Сырые данные (CPU, thermal, battery и др.): $ReportDirectory" -ForegroundColor DarkGray
