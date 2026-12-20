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
    if ($null -eq $Value -or [double]::IsNaN([double]$Value) -or [double]::IsInfinity([double]$Value)) { return $null }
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
$BatteryServiceTemp = $null
if ($null -ne $BatteryTempRaw -and $BatteryTempRaw -gt 0) {
    $BatteryServiceTemp = [math]::Round($BatteryTempRaw / 10.0, 1)
}
# BatteryService is the primary scoring source. A current Thermal HAL battery
# reading is used only when BatteryService did not expose a valid temperature.
$BatteryTemp = $BatteryServiceTemp
$BatteryTempSource = if ($null -ne $BatteryServiceTemp) { 'BatteryService' } else { 'unavailable' }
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

function Get-ThermalCategory([object]$TypeCode, [string]$SensorName) {
    # Android 14+ AIDL Thermal HAL TemperatureType values.
    $TypeMap = @{
        '0'='CPU'; '1'='GPU'; '2'='BATTERY'; '3'='SKIN'; '4'='USB_PORT';
        '5'='POWER_AMPLIFIER'; '6'='BCL_VOLTAGE'; '7'='BCL_CURRENT';
        '8'='BCL_PERCENTAGE'; '9'='NPU'; '10'='TPU'; '11'='DISPLAY';
        '12'='MODEM'; '13'='SOC'; '14'='WIFI'; '15'='CAMERA';
        '16'='FLASHLIGHT'; '17'='SPEAKER'; '18'='AMBIENT'; '19'='POGO'
    }
    $Code = if ($null -ne $TypeCode) { [string]$TypeCode } else { '' }
    if ($TypeMap.ContainsKey($Code)) { return $TypeMap[$Code] }

    $Name = [string]$SensorName
    if ($Name -match '(?i)battery|batt') { return 'BATTERY' }
    if ($Name -match '(?i)skin|surface|case') { return 'SKIN' }
    if ($Name -match '(?i)gpu') { return 'GPU' }
    if ($Name -match '(?i)cpu') { return 'CPU' }
    if ($Name -match '(?i)npu') { return 'NPU' }
    if ($Name -match '(?i)tpu') { return 'TPU' }
    if ($Name -match '(?i)soc') { return 'SOC' }
    return 'OTHER'
}
function Get-ThermalDisplayName([string]$Category, [string]$RawName) {
    if ($Category -eq 'OTHER') { return $RawName }
    if (-not [string]::IsNullOrWhiteSpace($RawName) -and $RawName -ne $Category) {
        return "$Category ($RawName)"
    }
    return $Category
}

$ThermalZones = @()
foreach ($Line in ((Read-TextFile 'thermal_zones.txt') -split '\r?\n')) {
    if ([string]::IsNullOrWhiteSpace($Line)) { continue }
    $Parts = $Line -split '[,|]', 3
    if ($Parts.Count -lt 3) { continue }
    $RawSensorName = $Parts[1].Trim()
    $TempC = Get-TemperatureC $Parts[2]
    if ($null -ne $TempC) {
        $Category = (Get-ThermalCategory $null $RawSensorName)
        $ThermalZones += [pscustomobject]@{
            Path = $Parts[0]
            Source = 'Kernel thermal sysfs'
            Name = (Get-ThermalDisplayName $Category $RawSensorName)
            RawName = $RawSensorName
            Category = $Category
            TypeCode = $null
            TempC = $TempC
        }
    }
}
function Get-ThermalObjectField([string]$ObjectText, [string]$Field) {
    $Pattern = '(?:^|,\s*)' + [regex]::Escape($Field) + '=([^,]*)'
    $Match = [regex]::Match($ObjectText, $Pattern)
    if ($Match.Success) { return $Match.Groups[1].Value.Trim() }
    return $null
}
function Get-CoolingCategory([object]$TypeCode, [string]$DeviceName) {
    # Android Thermal HAL AIDL CoolingType enum (separate from TemperatureType).
    $TypeMap = @{
        '0'='FAN'; '1'='BATTERY'; '2'='CPU'; '3'='GPU'; '4'='MODEM';
        '5'='NPU'; '6'='COMPONENT'; '7'='TPU'; '8'='POWER_AMPLIFIER';
        '9'='DISPLAY'; '10'='SPEAKER'; '11'='WIFI'; '12'='CAMERA';
        '13'='FLASHLIGHT'; '14'='USB_PORT'
    }
    $Code = if ($null -ne $TypeCode) { [string]$TypeCode } else { '' }
    if ($TypeMap.ContainsKey($Code)) { return $TypeMap[$Code] }

    $Name = [string]$DeviceName
    if ($Name -match '(?i)mali|gpu') { return 'GPU' }
    if ($Name -match '(?i)cpu') { return 'CPU' }
    if ($Name -match '(?i)npu') { return 'NPU' }
    if ($Name -match '(?i)tpu') { return 'TPU' }
    if ($Name -match '(?i)battery|batt') { return 'BATTERY' }
    if ($Name -match '(?i)display|lcd|backlight') { return 'DISPLAY' }
    if ($Name -match '(?i)modem') { return 'MODEM' }
    return 'OTHER'
}

$ThermalHalCurrentSensors = @()
$ThermalHalCachedSensors = @()
$CoolingDevices = @()
$HalThermalThresholds = @()
$ThermalSection = 'Unscoped'
$HasThermalSections = $ThermalText -match '(?im)^\s*(?:Cached temperatures|Current temperatures from HAL|Current cooling devices from HAL|Temperature static thresholds from HAL):'

foreach ($ThermalLine in ($ThermalText -split '\r?\n')) {
    if ($ThermalLine -match '^\s*Cached temperatures:') {
        $ThermalSection = 'Cached'
        continue
    }
    if ($ThermalLine -match '^\s*Current temperatures from HAL:') {
        $ThermalSection = 'Current'
        continue
    }
    if ($ThermalLine -match '^\s*Current cooling devices from HAL:') {
        $ThermalSection = 'Cooling'
        continue
    }
    if ($ThermalLine -match '^\s*Temperature static thresholds from HAL:') {
        $ThermalSection = 'Thresholds'
        continue
    }
    if ($ThermalLine -match '^\s*Temperature headroom thresholds:') {
        $ThermalSection = 'Headroom'
        continue
    }

    # Parse only Temperature{...} records here. CoolingDevice{...} has a
    # different enum and its mValue is a throttle state, never degrees Celsius.
    $TemperatureMatch = [regex]::Match($ThermalLine, '^\s*Temperature\{([^}]*)\}\s*$')
    if ($TemperatureMatch.Success) {
        $ObjectText = $TemperatureMatch.Groups[1].Value
        $RawTemperature = Get-ThermalObjectField $ObjectText 'mValue'
        $RawSensorName = Get-ThermalObjectField $ObjectText 'mName'
        $TypeCode = Get-ThermalObjectField $ObjectText 'mType'
        $Category = Get-ThermalCategory $TypeCode $RawSensorName
        $TempC = Get-TemperatureC $RawTemperature

        if ($null -ne $TempC) {
            $Reading = [pscustomobject]@{
                Path = 'thermalservice'
                Source = if ($ThermalSection -eq 'Cached') { 'Thermal HAL cached' } else { 'Thermal HAL current' }
                Name = Get-ThermalDisplayName $Category ([string]$RawSensorName)
                RawName = [string]$RawSensorName
                Category = $Category
                TypeCode = $TypeCode
                TempC = $TempC
            }
            if ($ThermalSection -eq 'Current') {
                $ThermalHalCurrentSensors += $Reading
            } elseif ($ThermalSection -eq 'Cached') {
                $ThermalHalCachedSensors += $Reading
            } elseif (-not $HasThermalSections) {
                # Compatibility with older/minimal fixtures that contain bare Temperature records.
                $Reading.Source = 'Thermal HAL current (unsectioned)'
                $ThermalHalCurrentSensors += $Reading
            }
        }
        continue
    }

    $CoolingMatch = [regex]::Match($ThermalLine, '^\s*CoolingDevice\{([^}]*)\}\s*$')
    if ($CoolingMatch.Success -and $ThermalSection -eq 'Cooling') {
        $ObjectText = $CoolingMatch.Groups[1].Value
        $RawValue = Get-ThermalObjectField $ObjectText 'mValue'
        $RawName = Get-ThermalObjectField $ObjectText 'mName'
        $TypeCode = Get-ThermalObjectField $ObjectText 'mType'
        $State = Parse-Number $RawValue
        if ($null -ne $State) {
            $CoolingDevices += [pscustomobject]@{
                Name = [string]$RawName
                Category = Get-CoolingCategory $TypeCode ([string]$RawName)
                TypeCode = $TypeCode
                State = $State
            }
        }
        continue
    }

    $ThresholdMatch = [regex]::Match($ThermalLine, '^\s*TemperatureThreshold\{([^}]*)\}\s*$')
    if ($ThresholdMatch.Success) {
        $ObjectText = $ThresholdMatch.Groups[1].Value
        $RawName = Get-ThermalObjectField $ObjectText 'mName'
        $TypeCode = Get-ThermalObjectField $ObjectText 'mType'
        $HotArrayMatch = [regex]::Match($ObjectText, 'mHotThrottlingThresholds=\[([^\]]*)\]')
        if ($HotArrayMatch.Success) {
            $HotValues = @(
                foreach ($Token in ($HotArrayMatch.Groups[1].Value -split ',')) {
                    $ThresholdC = Get-TemperatureC $Token.Trim()
                    if ($null -ne $ThresholdC) { $ThresholdC }
                }
            )
            if ($HotValues.Count -gt 0) {
                $Category = Get-ThermalCategory $TypeCode $RawName
                $HalThermalThresholds += [pscustomobject]@{
                    Name = Get-ThermalDisplayName $Category ([string]$RawName)
                    Category = $Category
                    MaxTempC = ($HotValues | Measure-Object -Maximum).Maximum
                    Values = $HotValues
                }
            }
        }
    }
}

# An unsectioned legacy Thermal service dump is treated as current only when
# it has no section headers at all. Cached readings are never a current fallback.
$CurrentThermalSensors = @($ThermalZones) + @($ThermalHalCurrentSensors)
$SkinSensors = @($ThermalHalCurrentSensors | Where-Object { $_.Category -eq 'SKIN' })
if ($SkinSensors.Count -eq 0) {
    $SkinSensors = @($ThermalZones | Where-Object { $_.Category -eq 'SKIN' })
}
$BatterySensors = @($ThermalHalCurrentSensors | Where-Object { $_.Category -eq 'BATTERY' })
if ($BatterySensors.Count -eq 0) {
    $BatterySensors = @($ThermalZones | Where-Object { $_.Category -eq 'BATTERY' })
}
$ChipSensors = @($ThermalHalCurrentSensors | Where-Object { $_.Category -in @('CPU','GPU','SOC','NPU','TPU') })
if ($ChipSensors.Count -eq 0) {
    $ChipSensors = @($ThermalZones | Where-Object { $_.Category -in @('CPU','GPU','SOC','NPU','TPU') })
}
$SkinHottest = $null
$BatterySensorHottest = $null
$ChipHottest = $null
$BatteryHalSensorHottest = $null
if ($SkinSensors.Count -gt 0) { $SkinHottest = $SkinSensors | Sort-Object TempC -Descending | Select-Object -First 1 }
if ($BatterySensors.Count -gt 0) { $BatterySensorHottest = $BatterySensors | Sort-Object TempC -Descending | Select-Object -First 1 }
if ($ThermalHalCurrentSensors.Count -gt 0) {
    $BatteryHalSensors = @($ThermalHalCurrentSensors | Where-Object { $_.Category -eq 'BATTERY' })
    if ($BatteryHalSensors.Count -gt 0) {
        $BatteryHalSensorHottest = $BatteryHalSensors | Sort-Object TempC -Descending | Select-Object -First 1
    }
}
if ($ChipSensors.Count -gt 0) { $ChipHottest = $ChipSensors | Sort-Object TempC -Descending | Select-Object -First 1 }

$BatteryHalTemp = if ($null -ne $BatteryHalSensorHottest) { $BatteryHalSensorHottest.TempC } else { $null }
$BatteryTempDelta = $null
$BatteryTemperatureWarning = $false
if ($null -eq $BatteryTemp -and $null -ne $BatteryHalTemp) {
    $BatteryTemp = $BatteryHalTemp
    $BatteryTempSource = 'Thermal HAL fallback'
}
if ($null -ne $BatteryServiceTemp -and $null -ne $BatteryHalTemp) {
    $BatteryTempDelta = [math]::Round([math]::Abs($BatteryServiceTemp - $BatteryHalTemp), 1)
    if ($BatteryTempDelta -gt 3.0) { $BatteryTemperatureWarning = $true }
}

$HighestHalThreshold = $null
if ($HalThermalThresholds.Count -gt 0) {
    $HighestHalThreshold = $HalThermalThresholds | Sort-Object MaxTempC -Descending | Select-Object -First 1
}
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
# Load average is shown as context, not scored as CPU utilisation.
# Package matches depend on the selected OEM profile and are not a device-health score.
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
$HistoryHeader = 'timestamp,score,coverage,battery_temp_c,battery_temp_source,battery_hal_temp_c,battery_temp_delta_c,battery_capacity_pct,battery_cycles,thermal_status,skin_temp_c,skin_sensor,chip_max_temp_c,chip_max_sensor,trip_threshold_max_c,mem_available_pct,psi_full_avg10,load_per_core,data_used_pct,bloat_count'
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
$SkinTemp = $null
$SkinSensor = $null
if ($null -ne $SkinHottest) { $SkinTemp = $SkinHottest.TempC; $SkinSensor = $SkinHottest.Name }
$ChipMaxTemp = $null
$ChipMaxSensor = $null
if ($null -ne $ChipHottest) { $ChipMaxTemp = $ChipHottest.TempC; $ChipMaxSensor = $ChipHottest.Name }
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
    $HistoryTimestamp, $OverallScore, $Coverage, $BatteryTemp, $BatteryTempSource,
    $BatteryHalTemp, $BatteryTempDelta, $CapacityHealth, (Parse-Number $CycleCount),
    $ThermalStatus, $SkinTemp, $SkinSensor,
    $ChipMaxTemp, $ChipMaxSensor, $TripMax, $MemAvailablePct, $PsiFull,
    $LoadPerCore, $StoragePct, $BloatCount
)
$CsvLine = (($HistoryFields | ForEach-Object { Csv-Field $_ }) -join ',') + [Environment]::NewLine
[System.IO.File]::AppendAllText($HistoryPath, $CsvLine, $Utf8NoBom)

$HistoryRows = @(Import-Csv -LiteralPath $HistoryPath)
$HistoricalTemps = @(
    foreach ($HistoryRow in $HistoryRows) {
        $Value = Parse-Number $HistoryRow.skin_temp_c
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
$Lines.Add("Battery temperature source: $BatteryTempSource")
if ($null -ne $BatteryServiceTemp -and $null -ne $BatteryHalTemp) {
    $Lines.Add("Battery temperature cross-check: BatteryService $(Format-Number $BatteryServiceTemp) C; current Thermal HAL $(Format-Number $BatteryHalTemp) C; delta $(Format-Number $BatteryTempDelta) C")
    if ($BatteryTemperatureWarning) {
        $Lines.Add('WARNING: Battery temperature sources differ by more than 3.0 C; the health score continues to use BatteryService.')
    } else {
        $Lines.Add('Battery temperature sources agree within the 3.0 C diagnostic tolerance.')
    }
} elseif ($null -ne $BatteryHalTemp) {
    $Lines.Add("Current Thermal HAL battery temperature: $(Format-Number $BatteryHalTemp) C")
} else {
    $Lines.Add('Current Thermal HAL battery temperature: unavailable')
}
$Lines.Add("Battery health status (Android): $(if ($null -ne $BatteryHealth) { $BatteryHealth } else { 'unavailable' })")
$Lines.Add("Battery status: $(if ($null -ne $BatteryStatus) { $BatteryStatus } else { 'unavailable' })")
$Lines.Add("Cycle count: $(if ($null -ne $CycleCount) { $CycleCount } else { 'unavailable' })")
$Lines.Add("Estimated capacity vs design: $(if ($null -ne $CapacityHealth) { "$(Format-Number $CapacityHealth)%" } else { 'unavailable' })")
$Lines.Add('')
$Lines.Add("Readable current thermal sensors: $($CurrentThermalSensors.Count)")
if ($null -ne $SkinHottest) {
    $Lines.Add("Device surface sensor (SKIN): $($SkinHottest.Name) $(Format-Number $SkinHottest.TempC) C")
    $Lines.Add("Historical maximum surface sensor: $(if ($null -ne $HistoricalMax) { "$(Format-Number $HistoricalMax) C" } else { 'unavailable' })")
} else {
    $Lines.Add('Device surface sensor (SKIN): unavailable - no explicitly classified SKIN sensor')
}
if ($null -ne $BatteryHalSensorHottest) {
    $Lines.Add("Thermal HAL current battery sensor: $($BatteryHalSensorHottest.Name) $(Format-Number $BatteryHalSensorHottest.TempC) C")
} elseif ($null -ne $BatterySensorHottest) {
    $Lines.Add("Kernel battery sensor: $($BatterySensorHottest.Name) $(Format-Number $BatterySensorHottest.TempC) C")
}
if ($null -ne $ChipHottest) {
    $Lines.Add("Highest chip sensor (CPU/GPU/SoC/NPU): $($ChipHottest.Name) $(Format-Number $ChipHottest.TempC) C")
} else {
    $Lines.Add('Chip sensors (CPU/GPU/SoC/NPU): unavailable')
}
if ($null -ne $HighestTripPoint) {
    $Lines.Add("Highest exposed trip threshold: $($HighestTripPoint.Name) $(Format-Number $HighestTripPoint.TempC) C (type: $($HighestTripPoint.Type))")
} else { $Lines.Add('Highest exposed trip threshold: unavailable') }
foreach ($Zone in ($CurrentThermalSensors | Sort-Object TempC -Descending | Select-Object -First 12)) {
    $SourceLabel = if ($Zone.Source) { $Zone.Source } else { 'current' }
    $Lines.Add(("  {0}: {1} C [{2}; {3}]" -f $Zone.Name, (Format-Number $Zone.TempC), $Zone.Category, $SourceLabel))
}
if ($ThermalHalCachedSensors.Count -gt 0) {
    $Lines.Add('Cached Thermal HAL values (last-known only; excluded from current readings, history and health score):')
    foreach ($CachedSensor in ($ThermalHalCachedSensors | Sort-Object Category,Name)) {
        $Lines.Add(("  {0}: {1} C [cached]" -f $CachedSensor.Name, (Format-Number $CachedSensor.TempC)))
    }
}
if ($CoolingDevices.Count -gt 0) {
    $Lines.Add('Cooling device states (driver-specific state values; not temperatures or percentages; 0 means no throttling, higher means deeper throttling):')
    foreach ($CoolingDevice in $CoolingDevices) {
        $Lines.Add(("  {0} ({1}): state {2} [CoolingType={3}]" -f
            $CoolingDevice.Category, $CoolingDevice.Name, (Format-Number $CoolingDevice.State 0), $CoolingDevice.TypeCode))
    }
}
if ($null -ne $HighestHalThreshold) {
    $Lines.Add("Highest Thermal HAL static hot threshold: $($HighestHalThreshold.Name) $(Format-Number $HighestHalThreshold.MaxTempC) C (configured threshold, not a current temperature)")
} else {
    $Lines.Add('Thermal HAL static hot thresholds: unavailable')
}
$Lines.Add("Android thermal status (0=none, 6=shutdown): $(if ($null -ne $ThermalStatus) { $ThermalStatus } else { 'unavailable' })")
$Lines.Add('')
if ($null -ne $MemTotal -and $null -ne $MemAvailable) {
    $Lines.Add("RAM total / available: $([math]::Round($MemTotal / 1024)) / $([math]::Round($MemAvailable / 1024)) MB")
    $Lines.Add("MemAvailable: $(Format-Number $MemAvailablePct)% of total")
} else { $Lines.Add('RAM: unavailable') }
$Lines.Add("Memory PSI full avg10: $(if ($null -ne $PsiFull) { "$(Format-Number $PsiFull)%" } else { 'unavailable' })")
$Lines.Add("Load average (1 min; not CPU %): $(if ($null -ne $LoadAvg) { Format-Number $LoadAvg 2 } else { 'unavailable' })")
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
$Lines.Add('- Thermal sensor names and thresholds are hardware-specific; HAL cached values and cooling-device states are not temperatures.')
$Lines.Add('- Cached Thermal HAL values are displayed for context only and are excluded from current readings, history and health scoring.')
$Lines.Add('- BatteryService is the primary battery-temperature source; a current Thermal HAL value is a cross-check (or an explicitly labelled fallback when BatteryService is unavailable).')
$Lines.Add('- Linux load average includes runnable and uninterruptible tasks; it is not CPU utilisation and is not included in this score.')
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
    @{ Name = 'Battery HAL temp C'; Property = 'battery_hal_temp_c' },
    @{ Name = 'Battery source delta C'; Property = 'battery_temp_delta_c' },
    @{ Name = 'Battery capacity %'; Property = 'battery_capacity_pct' },
    @{ Name = 'Thermal status'; Property = 'thermal_status' },
    @{ Name = 'Highest current surface sensor C'; Property = 'skin_temp_c' },
    @{ Name = 'Highest chip sensor C'; Property = 'chip_max_temp_c' },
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
$BatteryColor = if ($BatteryTemperatureWarning -or ($null -ne $BatteryTemp -and $BatteryTemp -gt 40)) { 'Yellow' } else { 'Green' }
Write-SummaryLine 'Батарея' $BatterySummary $BatteryColor

if ($null -ne $SkinHottest) {
    Write-SummaryLine 'Температура поверхности' "$($SkinHottest.Name) · $(Format-Number $SkinHottest.TempC) C" 'Green'
} else {
    Write-SummaryLine 'Температура поверхности' 'нет датчика SKIN; значение не подменяем CPU' 'DarkGray'
}
if ($null -ne $ChipHottest) {
    Write-SummaryLine 'Температура чипа' "$($ChipHottest.Name) · $(Format-Number $ChipHottest.TempC) C" 'Gray'
}
$TripSummary = if ($null -ne $HighestTripPoint) {
    "$($HighestTripPoint.Name) · $(Format-Number $HighestTripPoint.TempC) C (kernel)"
} elseif ($null -ne $HighestHalThreshold) {
    "$($HighestHalThreshold.Name) · $(Format-Number $HighestHalThreshold.MaxTempC) C (HAL static)"
} else {
    'не доступны'
}
Write-SummaryLine 'Thermal threshold' $TripSummary $(if ($null -ne $HighestTripPoint -or $null -ne $HighestHalThreshold) { 'Gray' } else { 'DarkGray' })

if ($null -ne $ThermalStatus) {
    $ThermalTextLabel = switch ($ThermalStatus) { 0 { '0/6 · без thermal throttling' } 1 { '1/6 · лёгкий' } 2 { '2/6 · умеренный' } 3 { '3/6 · серьёзный' } 4 { '4/6 · критический' } default { "$ThermalStatus/6 · аварийный" } }
    $ThermalColor = if ($ThermalStatus -eq 0) { 'Green' } elseif ($ThermalStatus -le 2) { 'Yellow' } else { 'Red' }
    Write-SummaryLine 'Android thermal status' $ThermalTextLabel $ThermalColor
}
if ($null -ne $MemAvailablePct) { Write-SummaryLine 'Свободная RAM' "$(Format-Number $MemAvailablePct)% доступно" 'Green' }
if ($null -ne $StoragePct) { Write-SummaryLine 'Занято /data' "$(Format-Number $StoragePct)% " 'Gray' }
if ($null -ne $LoadPerCore) {
    Write-SummaryLine 'Load average / core' "$(Format-Number $LoadPerCore 3) · не загрузка CPU в %" 'Gray'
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
