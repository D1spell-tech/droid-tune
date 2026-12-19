param(
    [Parameter(Mandatory = $true)]
    [string]$ReportDirectory
)

$ErrorActionPreference = 'Stop'

function Read-TextFile([string]$Name) {
    $Path = Join-Path $ReportDirectory $Name
    if (Test-Path -LiteralPath $Path) {
        return [System.IO.File]::ReadAllText($Path)
    }
    return ''
}

function Read-DumpValue([string]$FileName, [string]$Key) {
    $Text = Read-TextFile $FileName
    $Pattern = '(?im)^\s*' + [regex]::Escape($Key) + '\s*:\s*(.*?)\s*$'
    $Match = [regex]::Match($Text, $Pattern)
    if ($Match.Success) { return $Match.Groups[1].Value.Trim() }
    return $null
}

function Read-KeyValue([string]$FileName, [string]$Key) {
    $Text = Read-TextFile $FileName
    $Pattern = '(?im)^' + [regex]::Escape($Key) + '=(.*?)\s*$'
    $Match = [regex]::Match($Text, $Pattern)
    if ($Match.Success) { return $Match.Groups[1].Value.Trim() }
    return $null
}

function Parse-Number([object]$Value) {
    if ($null -eq $Value) { return $null }
    $Number = 0.0
    if ([double]::TryParse([string]$Value, [Globalization.NumberStyles]::Float,
            [Globalization.CultureInfo]::InvariantCulture, [ref]$Number)) {
        return $Number
    }
    return $null
}

$NewLine = [Environment]::NewLine
$BatteryLevel = Read-DumpValue 'battery.txt' 'level'
$BatteryTempRaw = Parse-Number (Read-DumpValue 'battery.txt' 'temperature')
$BatteryTemp = $null
if ($null -ne $BatteryTempRaw -and $BatteryTempRaw -gt 0) {
    $BatteryTemp = [math]::Round($BatteryTempRaw / 10.0, 1)
}
$BatteryHealth = Read-DumpValue 'battery.txt' 'health'
$BatteryStatus = Read-DumpValue 'battery.txt' 'status'
$CycleCount = Read-KeyValue 'battery_sysfs.txt' 'cycle_count'
$ChargeFull = Parse-Number (Read-KeyValue 'battery_sysfs.txt' 'charge_full')
$ChargeDesign = Parse-Number (Read-KeyValue 'battery_sysfs.txt' 'charge_full_design')
$CapacityHealth = $null
if ($null -ne $ChargeFull -and $null -ne $ChargeDesign -and $ChargeFull -gt 0 -and $ChargeDesign -gt 0) {
    $CapacityHealth = [math]::Round(($ChargeFull / $ChargeDesign) * 100.0, 1)
}

$ThermalStatus = $null
$ThermalText = Read-TextFile 'thermalservice.txt'
$ThermalMatch = [regex]::Match($ThermalText, '(?im)(?:Thermal Status|mStatus)\D*([0-6])')
if ($ThermalMatch.Success) { $ThermalStatus = [int]$ThermalMatch.Groups[1].Value }

$ThermalZones = @()
foreach ($Line in ((Read-TextFile 'thermal_zones.txt') -split '\r?\n')) {
    if ([string]::IsNullOrWhiteSpace($Line)) { continue }
    $Parts = $Line -split ',', 3
    if ($Parts.Count -lt 3) { continue }
    $RawTemp = Parse-Number $Parts[2]
    if ($null -eq $RawTemp) { continue }
    $TempC = $RawTemp
    if ($TempC -gt 200 -or $TempC -lt -200) { $TempC = $TempC / 1000.0 }
    if ($TempC -gt 0 -and $TempC -lt 150) {
        $ThermalZones += [pscustomobject]@{
            Path = $Parts[0]
            Name = $Parts[1]
            TempC = [math]::Round($TempC, 1)
        }
    }
}
if ($ThermalZones.Count -eq 0) {
    foreach ($ThermalLine in ($ThermalText -split '\r?\n')) {
        $Match = [regex]::Match($ThermalLine, 'mValue=([0-9]+(?:\.[0-9]+)?).*mName=([^,}\s]+)')
        if ($Match.Success) {
            $TempC = Parse-Number $Match.Groups[1].Value
            if ($null -ne $TempC -and $TempC -gt 0 -and $TempC -lt 150) {
                $ThermalZones += [pscustomobject]@{
                    Path = 'thermalservice'
                    Name = $Match.Groups[2].Value
                    TempC = [math]::Round($TempC, 1)
                }
            }
        }
    }
}
$Hottest = $null
if ($ThermalZones.Count -gt 0) {
    $Hottest = $ThermalZones | Sort-Object TempC -Descending | Select-Object -First 1
}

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
if ($CpuLines.Count -gt 0 -and $CpuLines[0] -match '^\s*([0-9]+(?:\.[0-9]+)?)') {
    $LoadAvg = Parse-Number $Matches[1]
}
if ($CpuSummary -match '(?im)^cores=(\d+)') { $Cores = [int]$Matches[1] }
$LoadPerCore = $null
if ($null -ne $LoadAvg -and $null -ne $Cores -and $Cores -gt 0) {
    $LoadPerCore = [math]::Round($LoadAvg / $Cores, 3)
}

$StorageHealthText = Read-TextFile 'storage_health.txt'
$CpuTopLines = @((Read-TextFile 'cpuinfo.txt') -split '\r?\n' | Select-Object -First 12)
$StoragePct = $null
foreach ($Line in ((Read-TextFile 'storage.txt') -split '\r?\n')) {
    $Parts = $Line.Trim() -split '\s+'
    if ($Parts.Count -ge 6 -and ($Parts[-1] -eq '/data' -or $Parts[-1].StartsWith('/data/'))) {
        $UseMatch = [regex]::Match($Line, '(\d+)%')
        if ($UseMatch.Success) {
            $StoragePct = [double]$UseMatch.Groups[1].Value
            break
        }
    }
}

# The score is a transparent heuristic over available metrics only.
# It is not a device-health certification or a before/after performance benchmark.
$Scores = [System.Collections.Generic.List[double]]::new()
$Weights = [System.Collections.Generic.List[int]]::new()
if ($null -ne $CapacityHealth) {
    $Score = if ($CapacityHealth -ge 90) { 100 } elseif ($CapacityHealth -ge 80) { 80 } elseif ($CapacityHealth -ge 70) { 55 } else { 25 }
    $Scores.Add($Score); $Weights.Add(10)
}
if ($null -ne $BatteryTemp) {
    $Score = if ($BatteryTemp -le 35) { 100 } elseif ($BatteryTemp -le 40) { 80 } elseif ($BatteryTemp -le 45) { 55 } else { 25 }
    $Scores.Add($Score); $Weights.Add(10)
}
if ($null -ne $ThermalStatus -and $ThermalStatus -ge 0 -and $ThermalStatus -le 6) {
    $Score = switch ($ThermalStatus) {
        0 { 100 } 1 { 90 } 2 { 70 } 3 { 45 } 4 { 25 } default { 5 }
    }
    $Scores.Add($Score); $Weights.Add(20)
}
if ($null -ne $PsiFull) {
    $Score = if ($PsiFull -le 0.1) { 100 } elseif ($PsiFull -le 1) { 80 } elseif ($PsiFull -le 5) { 55 } else { 25 }
    $Scores.Add($Score); $Weights.Add(20)
}
if ($null -ne $LoadPerCore) {
    $Score = if ($LoadPerCore -le 0.5) { 100 } elseif ($LoadPerCore -le 1) { 80 } elseif ($LoadPerCore -le 2) { 55 } else { 30 }
    $Scores.Add($Score); $Weights.Add(20)
}
if ($null -ne $StoragePct) {
    $Score = if ($StoragePct -le 80) { 100 } elseif ($StoragePct -le 90) { 80 } elseif ($StoragePct -le 95) { 55 } else { 25 }
    $Scores.Add($Score); $Weights.Add(20)
}

$Coverage = 0
$OverallScore = $null
if ($Weights.Count -gt 0) {
    $Coverage = ($Weights | Measure-Object -Sum).Sum
    $WeightedTotal = 0.0
    for ($Index = 0; $Index -lt $Weights.Count; $Index++) {
        $WeightedTotal += $Scores[$Index] * $Weights[$Index]
    }
    $OverallScore = [math]::Round($WeightedTotal / $Coverage)
}

$Lines = [System.Collections.Generic.List[string]]::new()
$Lines.Add('SYSTEM CONDITION ASSESSMENT — heuristic snapshot, not a benchmark')
$Lines.Add('')
$Lines.Add("Battery level: $(if ($null -ne $BatteryLevel) { $BatteryLevel } else { 'unavailable' })%")
$Lines.Add("Battery temperature: $(if ($null -ne $BatteryTemp) { $BatteryTemp } else { 'unavailable' }) C")
$Lines.Add("Battery health status (Android): $(if ($null -ne $BatteryHealth) { $BatteryHealth } else { 'unavailable' })")
$Lines.Add("Battery status: $(if ($null -ne $BatteryStatus) { $BatteryStatus } else { 'unavailable' })")
$Lines.Add("Cycle count: $(if ($null -ne $CycleCount) { $CycleCount } else { 'unavailable' })")
$Lines.Add("Estimated capacity vs design: $(if ($null -ne $CapacityHealth) { $CapacityHealth } else { 'unavailable' })%")
$Lines.Add('')
$Lines.Add("Readable thermal zones: $($ThermalZones.Count)")
if ($null -ne $Hottest) {
    $Lines.Add("Highest thermal zone: $($Hottest.Name) | $($Hottest.TempC) C")
} else {
    $Lines.Add('Highest thermal zone: unavailable')
}
foreach ($Zone in ($ThermalZones | Select-Object -First 12)) {
    $Lines.Add(("  {0}: {1} C" -f $Zone.Name, $Zone.TempC))
}
$Lines.Add("Android thermal status (0=none, 6=shutdown): $(if ($null -ne $ThermalStatus) { $ThermalStatus } else { 'unavailable' })")
$Lines.Add('')
if ($null -ne $MemTotal -and $null -ne $MemAvailable) {
    $Lines.Add("RAM total / available: $([math]::Round($MemTotal / 1024)) / $([math]::Round($MemAvailable / 1024)) MB")
    $Lines.Add("MemAvailable: $MemAvailablePct% of total")
} else {
    $Lines.Add('RAM: unavailable')
}
$Lines.Add("Memory PSI full avg10: $(if ($null -ne $PsiFull) { $PsiFull } else { 'unavailable' })%")
$Lines.Add("CPU load average (1 min): $(if ($null -ne $LoadAvg) { $LoadAvg } else { 'unavailable' })")
$Lines.Add("Logical CPU cores: $(if ($null -ne $Cores) { $Cores } else { 'unavailable' })")
$Lines.Add("Load average per core: $(if ($null -ne $LoadPerCore) { $LoadPerCore } else { 'unavailable' })")
$Lines.Add("Data partition usage: $(if ($null -ne $StoragePct) { $StoragePct } else { 'unavailable' })%")
if (-not [string]::IsNullOrWhiteSpace($StorageHealthText)) {
    $Lines.Add('Readable storage health descriptors (raw):')
    foreach ($Descriptor in ($StorageHealthText -split '\r?\n' | Where-Object { $_ -and $_ -notmatch 'Permission denied|No such file' } | Select-Object -First 12)) {
        $Lines.Add($Descriptor)
    }
} else {
    $Lines.Add('Storage health descriptors: unavailable or restricted')
}
if ($CpuTopLines.Count -gt 0) {
    $Lines.Add('')
    $Lines.Add('Top CPU consumers (raw dumpsys cpuinfo, first 12 lines):')
    foreach ($CpuLine in $CpuTopLines) { $Lines.Add($CpuLine) }
}
$Lines.Add('')
if ($null -eq $OverallScore) {
    $Lines.Add('Overall condition score: unavailable (not enough readable metrics)')
    $Lines.Add('Data coverage: 0/100 weighted points')
} else {
    $Lines.Add("Overall condition score: $OverallScore/100")
    $Lines.Add("Data coverage: $Coverage/100 weighted points")
    if ($Coverage -lt 50) {
        $Lines.Add('Confidence: LOW — too many metrics are unavailable.')
    } elseif ($Coverage -lt 75) {
        $Lines.Add('Confidence: LIMITED — interpret this as a rough snapshot.')
    } else {
        $Lines.Add('Confidence: BETTER — still a heuristic, not a health certification.')
    }
}
$Lines.Add('')
$Lines.Add('Interpretation limits:')
$Lines.Add('- RAM occupancy and process count are not, by themselves, proof of a problem.')
$Lines.Add('- Thermal sensor names and thresholds are hardware-specific.')
$Lines.Add('- Missing battery capacity data is not treated as a fault.')
$Lines.Add('- This score describes the current snapshot; it does not prove optimization or speed.')

$Report = $Lines -join [Environment]::NewLine
$OutputPath = Join-Path $ReportDirectory 'assessment.txt'
[System.IO.File]::WriteAllText($OutputPath, $Report + [Environment]::NewLine, [System.Text.UTF8Encoding]::new($false))

function To-CsvValue([object]$Value) {
    if ($null -eq $Value) { return '' }
    return ([string]$Value).Replace(',', '.')
}
$HistoryPath = Join-Path $ReportDirectory 'history.csv'
$HistoryHeader = 'timestamp,battery_temp_c,battery_capacity_pct,battery_cycles,thermal_status,mem_available_pct,memory_psi_full_avg10,load_avg_per_core,data_used_pct,score,coverage'
if (-not (Test-Path -LiteralPath $HistoryPath)) {
    [System.IO.File]::WriteAllText($HistoryPath, $HistoryHeader + [Environment]::NewLine, [System.Text.UTF8Encoding]::new($false))
}
$HistoryTimestamp = Get-Date -Format "yyyy-MM-ddTHH:mm:sszzz"
$HistoryFields = @(
    $HistoryTimestamp,
    (To-CsvValue $BatteryTemp),
    (To-CsvValue $CapacityHealth),
    (To-CsvValue (Parse-Number $CycleCount)),
    (To-CsvValue $ThermalStatus),
    (To-CsvValue $MemAvailablePct),
    (To-CsvValue $PsiFull),
    (To-CsvValue $LoadPerCore),
    (To-CsvValue $StoragePct),
    (To-CsvValue $OverallScore),
    [string]$Coverage
)
[System.IO.File]::AppendAllText($HistoryPath, (($HistoryFields -join ',') + [Environment]::NewLine), [System.Text.UTF8Encoding]::new($false))

$HistoryRows = @(Import-Csv -LiteralPath $HistoryPath)
$HistorySummary = [System.Collections.Generic.List[string]]::new()
$HistorySummary.Add('READ-ONLY DIAGNOSTIC HISTORY')
$HistorySummary.Add("Observations: $($HistoryRows.Count)")
$HistoryMetrics = @(
    @{ Name = 'Battery temp C'; Property = 'battery_temp_c' },
    @{ Name = 'Battery capacity %'; Property = 'battery_capacity_pct' },
    @{ Name = 'Battery cycles'; Property = 'battery_cycles' },
    @{ Name = 'Thermal status'; Property = 'thermal_status' },
    @{ Name = 'RAM available %'; Property = 'mem_available_pct' },
    @{ Name = 'Memory PSI full avg10 %'; Property = 'memory_psi_full_avg10' },
    @{ Name = 'CPU load per core'; Property = 'load_avg_per_core' },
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
        $Averages = $Values | Measure-Object -Average -Minimum -Maximum
        $HistorySummary.Add(("{0}: n={1} mean={2:F2} min={3:F2} max={4:F2}" -f
            $Metric.Name, $Values.Count, $Averages.Average, $Averages.Minimum, $Averages.Maximum))
    } else {
        $HistorySummary.Add("$($Metric.Name): unavailable")
    }
}
$HistorySummary.Add('These are repeated snapshots, not a controlled benchmark.')
$HistoryReport = $HistorySummary -join [Environment]::NewLine
$HistoryOutputPath = Join-Path $ReportDirectory 'history_summary.txt'
[System.IO.File]::WriteAllText($HistoryOutputPath, $HistoryReport + [Environment]::NewLine, [System.Text.UTF8Encoding]::new($false))
Write-Output $Report
Write-Output $HistoryReport
