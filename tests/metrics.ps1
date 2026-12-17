#Requires -Version 7.0
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\..\scripts\metrics.ps1"

function Assert([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

foreach ($iteration in 1..10) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    Wait-Observation $clock 10
    Assert ($clock.Elapsed.TotalMilliseconds -ge 10) 'Observation finished before its deadline.'
}

$contract = Get-GridContract
$valid = @{ workload = 'grid-v2'; updates = 300; checksum = '33ce52f55e5cde5f'
    pid = 123; first_tick_to_model_done_ms = 100.0 }
Assert-ModelReport $valid $contract 123
foreach ($change in @(
    @{ workload = 'graphs-v1' }, @{ updates = 299 }, @{ checksum = 'wrong' },
    @{ pid = 124 }, @{ first_tick_to_model_done_ms = -1 },
    @{ first_tick_to_model_done_ms = [double]::NaN },
    @{ first_tick_to_model_done_ms = '100' }
)) {
    $invalid = $valid.Clone()
    foreach ($key in $change.Keys) { $invalid[$key] = $change[$key] }
    $rejected = $false
    try { Assert-ModelReport $invalid $contract 123 } catch { $rejected = $true }
    Assert $rejected "Invalid report was accepted: $($change.Keys)"
}

function Sample([double]$Cpu, [bool]$Warmup = $false) {
    [pscustomobject]@{
        case = 'grid'; app = 'gpui'; warmup = $Warmup; condition = 'noisy'; boundary = 'model-done'
        measurement_schema = 6
        window_visible_ms = 1; launch_to_boundary_ms = 2; launch_to_boundary_cpu_ms = $Cpu
        first_tick_to_model_done_ms = 3; boundary_working_set_bytes = 4; boundary_private_bytes = 5
        observation_elapsed_ms = 1000; observation_cpu_ms = 6; observation_cpu_ms_per_second = 6
        final_working_set_bytes = 7; final_private_bytes = 8; lifetime_peak_working_set_bytes = 9
        gpu_dedicated_bytes = $null; gpu_shared_bytes = $null
    }
}
$rows = @((Sample 1000 $true), (Sample 10), (Sample 30))
$summary = @(Get-RunSummary $rows)
$cpu = $summary | Where-Object metric -EQ launch_to_boundary_cpu_ms
Assert ($cpu.samples -eq 2 -and $cpu.median -eq 20 -and $cpu.minimum -eq 10 -and $cpu.maximum -eq 30) `
    'Warmup exclusion or even median is incorrect.'
$gpu = $summary | Where-Object metric -EQ gpu_dedicated_bytes
Assert ($gpu.samples -eq 0 -and $null -eq $gpu.median) 'Unavailable GPU memory became zero.'
$rows += Sample 20
$cpu = Get-RunSummary $rows | Where-Object metric -EQ launch_to_boundary_cpu_ms
Assert ($cpu.samples -eq 3 -and $cpu.median -eq 20) 'Odd median is incorrect.'
$quiet = Sample 900
$quiet.condition = 'quiet'
$separate = @(Get-RunSummary ($rows + $quiet) | Where-Object metric -EQ launch_to_boundary_cpu_ms)
Assert ($separate.Count -eq 2) 'Different machine conditions were combined.'
Assert (@(Get-RunSummary @((Sample 1000 $true))).Count -eq 0) 'Warmup-only data has a summary.'
$old = Sample 20
$new = Sample 30
$new.measurement_schema = 7
$separate = @(Get-RunSummary @($old, $new) | Where-Object metric -EQ launch_to_boundary_cpu_ms)
Assert ($separate.Count -eq 2) 'Different sampling protocols were combined.'
foreach ($elapsed in 5000, 5050, 5100) {
    Assert ((Read-EarlyCpu 123 $elapsed 42).status -eq 'available') 'An on-deadline CPU sample was rejected.'
}
foreach ($elapsed in 4999, 5101, 9000) {
    $sample = Read-EarlyCpu 123 $elapsed 42
    Assert ($sample.status -eq 'late' -and $sample.cpu_ms -eq 42 -and $sample.elapsed_ms -eq $elapsed) `
        'Off-deadline CPU was mislabeled as five seconds or its raw evidence was discarded.'
}

function Get-CimInstance {
    [CmdletBinding()]
    param($ClassName, $Filter, $OperationTimeoutSec)
    $script:gpuInstances
}
$script:gpuInstances = @(
    [pscustomobject]@{ Name = 'pid_123_luid_0_phys_0'; DedicatedUsage = 10; SharedUsage = 20
        TotalCommitted = 30; Timestamp_Sys100NS = 1 },
    [pscustomobject]@{ Name = 'pid_123_luid_1_phys_0'; DedicatedUsage = 30; SharedUsage = 40
        TotalCommitted = 70; Timestamp_Sys100NS = 1 },
    [pscustomobject]@{ Name = 'pid_1234_luid_0_phys_0'; DedicatedUsage = 999; SharedUsage = 999
        TotalCommitted = 999; Timestamp_Sys100NS = 1 }
)
try {
    $gpu = Read-GpuMemory 123
    Assert ($gpu.status -eq 'available' -and $gpu.dedicated_bytes -eq 40 -and $gpu.shared_bytes -eq 60) `
        'GPU aggregation included a different PID or omitted an adapter.'
    $script:gpuInstances = @()
    $gpu = Read-GpuMemory 123
    Assert ($gpu.status -eq 'unavailable' -and $null -eq $gpu.dedicated_bytes -and $gpu.error) `
        'Missing GPU counters were not explicitly unavailable.'
} finally {
    Remove-Item Function:\Get-CimInstance
}

$path = Join-Path ([IO.Path]::GetTempPath()) "ui-compare-$([guid]::NewGuid()).json"
try {
    Write-JsonFile @() $path
    Assert ((Get-Content -LiteralPath $path -Raw).Trim() -eq '[]') 'Empty array was not preserved.'
    Write-JsonFile @($cpu) $path
    $parsed = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -NoEnumerate
    Assert ($parsed -is [array] -and $parsed.Count -eq 1) 'One-element array was not preserved.'
    Assert (-not (Test-Path "$path.pending")) 'Pending report remained after publication.'
} finally {
    Remove-Item -LiteralPath $path -ErrorAction SilentlyContinue
}
Write-Host 'Report validation, summaries and atomic JSON output passed. No windows opened.'

$runtimePath = Join-Path ([IO.Path]::GetTempPath()) "ui-compare-runtime-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path "$runtimePath\deps", "$runtimePath\assets" | Out-Null
try {
    foreach ($file in 'app.exe', 'other.exe', 'runtime.dll', 'resources.pri', 'app.manifest',
        'app.pdb', 'deps\ignored.dll', 'assets\helper.exe') {
        [IO.File]::WriteAllText((Join-Path $runtimePath $file), '')
    }
    $found = @(Get-RuntimeFiles $runtimePath @('app.exe') | ForEach-Object {
        [IO.Path]::GetRelativePath($runtimePath, $_.FullName)
    })
    foreach ($file in 'app.exe', 'runtime.dll', 'resources.pri', 'app.manifest', 'assets\helper.exe') {
        Assert ($file -in $found) "Runtime inventory omitted $file"
    }
    Assert ($found.Count -eq 5) 'Runtime inventory included another sample, symbols or build internals.'
} finally {
    Remove-Item -LiteralPath $runtimePath -Recurse
}
Write-Host 'Runtime inventory includes root DLLs and nested helpers, excluding build artifacts.'
