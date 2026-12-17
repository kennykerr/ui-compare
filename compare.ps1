#Requires -Version 7.0
# Nothing is launched without -Run.
[CmdletBinding()]
param(
    [switch]$Build,
    [switch]$Run,
    [switch]$NoProbe,
    [ValidateSet('grid', 'graphs', 'table', 'editor', 'all')]
    [ValidateCount(1, 4)][string[]]$Workload = @('grid'),
    [ValidateSet('windows-ui', 'reactor', 'gpui')]
    [ValidateCount(1, 3)][string[]]$Apps = @('windows-ui', 'reactor', 'gpui'),
    [ValidateRange(1, 20)][int]$Runs = 1,
    [ValidateRange(0, 5)][int]$Warmups = 0,
    [ValidateRange(1, 60)][int]$ObservationSeconds = 5,
    [ValidateRange(30, 600)][int]$TimeoutSeconds = 180,
    [ValidateSet(1000, 10000, 100000)][int[]]$Rows = @(10000),
    [string[]]$InputFile = @(),
    [ValidateSet('noisy', 'quiet')][string]$Condition = 'noisy',
    [string]$Notes = ''
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\scripts\metrics.ps1"
. "$PSScriptRoot\scripts\report.ps1"
. "$PSScriptRoot\scripts\probe.ps1"
$probeInput = @{ table = 'wheel 10'; editor = 'key 20' }
$Workload = if ('all' -in $Workload) { @('grid', 'graphs', 'table', 'editor') } else {
    @($Workload | Select-Object -Unique)
}
$Apps = @($Apps | Select-Object -Unique)
if ($InputFile.Count -and 'editor' -notin $Workload) { throw '-InputFile requires editor.' }
if ($PSBoundParameters.ContainsKey('Rows') -and 'table' -notin $Workload) {
    throw '-Rows requires table.'
}
$inputs = @($InputFile | ForEach-Object { (Resolve-Path -LiteralPath $_).Path } |
    Select-Object -Unique)
foreach ($inputPath in $inputs) {
    if (-not (Test-Path -LiteralPath $inputPath -PathType Leaf)) { throw "Not a file: $inputPath" }
    if ($Run -and $inputPath.StartsWith("$PSScriptRoot\", [StringComparison]::OrdinalIgnoreCase) -and
        -not $inputPath.StartsWith("$PSScriptRoot\fixtures\", [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Put editor inputs under fixtures or outside the repository, not in the source snapshot.'
    }
}
$prefixes = @{ 'windows-ui' = 'ui'; reactor = 'reactor'; gpui = 'gpui' }
$contracts = @{
    grid = Get-GridContract
    graphs = @{ Id = 'graphs-v1'; Updates = 150; Checksum = 'a34b5db6a3a96c72' }
}
$cases = @(foreach ($work in $Workload) {
    if ($work -eq 'grid') {
        [pscustomobject]@{ id = 'grid-v2'; workload = $work; arguments = @()
            input = $null; cells = 1250 }
    } elseif ($work -eq 'table') {
        foreach ($count in $Rows | Select-Object -Unique) {
            [pscustomobject]@{ id = "table-$count"; workload = $work; arguments = @('--rows', "$count"); input = $null }
        }
    } elseif ($work -eq 'editor' -and $inputs.Count) {
        for ($index = 0; $index -lt $inputs.Count; $index++) {
            $inputPath = $inputs[$index]
            [pscustomobject]@{
                id = "editor-$index-$([IO.Path]::GetFileNameWithoutExtension($inputPath) -replace '[^a-zA-Z0-9._-]', '_')"
                workload = $work
                arguments = @("`"$inputPath`"")
                input = @{ path = $inputPath; bytes = (Get-Item -LiteralPath $inputPath).Length
                    sha256 = (Get-FileHash -LiteralPath $inputPath).Hash }
            }
        }
    } else {
        [pscustomobject]@{ id = $work; workload = $work; arguments = @(); input = $null }
    }
})

Push-Location $PSScriptRoot
$output = $null
$manifest = $null
try {
    if ($Run) {
        Initialize-WindowProbe
        if (-not $NoProbe -and (Get-Process LogonUI -ErrorAction SilentlyContinue)) {
            throw 'The workstation is locked; screen capture needs an unlocked, idle desktop (or use -NoProbe).'
        }
        foreach ($app in $Apps) {
            foreach ($work in $Workload) {
                $name = "$($prefixes[$app])-$work"
                $running = @(Get-Process -Name $name -ErrorAction SilentlyContinue)
                if ($running.Count) {
                    throw "Close existing $name previews before measuring (PIDs: $($running.Id -join ', '))."
                }
            }
        }
        $output = Join-Path $PSScriptRoot ("results\" + (Get-Date -Format 'yyyyMMdd-HHmmss-fff'))
        New-Item -ItemType Directory -Path $output | Out-Null
        $manifest = [ordered]@{
            schema = 6; status = 'preparing'; condition = $Condition; notes = $Notes
            started_utc = [DateTime]::UtcNow.ToString('o')
            applications = $Apps; cases = $cases; measured_rounds = $Runs; warmup_rounds = $Warmups
            observation_seconds = $ObservationSeconds; timeout_seconds = $TimeoutSeconds
            observation_start = 'after both the workload boundary and the first-five-second CPU sample'
            early_cpu_max_overshoot_ms = 100
            foreground_policy = 'quiet: one SetForegroundWindow request after visibility; no input injection or retries'
            command = $MyInvocation.Line
            rustc = (& rustc --version)
            build_environment = @(Read-BuildEnvironment)
            os = [Environment]::OSVersion.VersionString
            powershell = $PSVersionTable.PSVersion.ToString()
            logical_processors = [Environment]::ProcessorCount
            cpu = Read-Optional { Get-CimInstance Win32_Processor | Select-Object Name, NumberOfCores, NumberOfLogicalProcessors }
            memory = Read-Optional { Get-CimInstance Win32_OperatingSystem | Select-Object TotalVisibleMemorySize, FreePhysicalMemory }
            gpu = Read-Optional { Get-CimInstance Win32_VideoController | Select-Object Name, DriverVersion,
                CurrentHorizontalResolution, CurrentVerticalResolution, CurrentRefreshRate }
            theme = Read-Optional { Get-ItemPropertyValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' AppsUseLightTheme }
            power_plan = Read-Optional {
                $plan = & powercfg /GETACTIVESCHEME
                if ($LASTEXITCODE -ne 0) { throw 'powercfg failed' }
                $plan
            }
            battery = Read-Optional { @(Get-CimInstance Win32_Battery | Select-Object BatteryStatus, EstimatedChargeRemaining) }
            unsupported_metrics = @('physical-display', 'GPU-execution', 'DWM-cost', 'established-idle')
            probe = $(if ($NoProbe) { 'off' } else {
                @{ method = 'Desktop Duplication of the window client area; DWM present times, not physical display'
                    settled = 'first frame after which every frame matches the final one within 0.1% of pixels'
                    capture_stops = '2 s after content settles, before the CPU observation where possible'
                    input = $probeInput
                    response = 'first presented frame after SendInput with at least 24 changed 4x4-filtered pixels'
                    input_phase = 'after the memory and GPU reads, before close' }
            })
            builds = @(); binaries = @()
        }
        Write-JsonFile $manifest "$output\manifest.json"
        Copy-Source $PSScriptRoot "$output\source"
        $sourceFiles = @(Get-ChildItem "$output\source" -Recurse -File | ForEach-Object {
            @{ file = [IO.Path]::GetRelativePath("$output\source", $_.FullName)
                bytes = $_.Length; sha256 = (Get-FileHash -LiteralPath $_.FullName).Hash }
        })
        Write-JsonFile $sourceFiles "$output\source-files.json"
    }
    $probeExe = $null
    if ($Run -and -not $NoProbe) {
        Write-Host 'Building probe...'
        & cargo build --locked --release --quiet --manifest-path probe\Cargo.toml > "$output\build-probe.txt" 2>&1
        if ($LASTEXITCODE -ne 0) { throw "Probe build failed; see $output\build-probe.txt." }
        $probeExe = Join-Path $PSScriptRoot 'probe\target\release\compare-probe.exe'
    }
    foreach ($app in $Apps) {
        if ($Build -or $Run) {
            $arguments = @('build', '--locked', '--release', '--manifest-path', "apps\$app\Cargo.toml",
                '--target-dir', "apps\$app\target")
            foreach ($work in $Workload) { $arguments += @('--bin', "$($prefixes[$app])-$work") }
            Write-Host "Building $app..."
            $buildClock = [Diagnostics.Stopwatch]::StartNew()
            if ($Run) { & cargo @arguments > "$output\build-$app.txt" 2>&1 }
            else { & cargo @arguments }
            if ($LASTEXITCODE -ne 0) { throw "$app build failed; see its build log when running." }
            if ($Run) {
                $manifest.builds += @{ app = $app; command = @('cargo') + $arguments
                    elapsed_ms = $buildClock.Elapsed.TotalMilliseconds; cache = 'existing target, not a build benchmark' }
                $release = Join-Path $PSScriptRoot "apps\$app\target\release"
                $runtime = @(Get-RuntimeFiles $release @($Workload | ForEach-Object { "$($prefixes[$app])-$_.exe" }))
                $manifest.binaries += @($runtime | ForEach-Object {
                    @{ app = $app; file = [IO.Path]::GetRelativePath($release, $_.FullName)
                        bytes = $_.Length; sha256 = (Get-FileHash -LiteralPath $_.FullName).Hash }
                })
            }
        }
    }
    if (-not $Run) {
        foreach ($work in $Workload) {
            foreach ($app in $Apps) {
                [pscustomobject]@{ Workload = $work; App = $app; Source = "apps\$app\$work\src\main.rs"
                    Built = Test-Path "apps\$app\target\release\$($prefixes[$app])-$work.exe" }
            }
        }
        Write-Host 'No apps launched. See docs\measurement.md before using -Run.'
        return
    }
    foreach ($file in $sourceFiles) {
        if ((Get-FileHash -LiteralPath (Join-Path $PSScriptRoot $file.file)).Hash -cne $file.sha256) {
            throw "Source changed during preparation: $($file.file)"
        }
    }
    $manifest.status = 'running'
    Write-JsonFile $manifest "$output\manifest.json"
    Initialize-GpuMemory
    $rowsOut = [Collections.Generic.List[object]]::new()
    $geometryExpected = $null
    foreach ($case in $cases) {
        for ($round = 0; $round -lt $Warmups + $Runs; $round++) {
            for ($offset = 0; $offset -lt $Apps.Count; $offset++) {
                $app = $Apps[($round + $offset) % $Apps.Count]
                $prefix = Join-Path $output "$($case.id)-$round-$app"
                $contract = $contracts[$case.workload]
                $reportPath = "$prefix.model.json"
                $arguments = @($case.arguments; if ($null -ne $contract) { '--report'; "`"$reportPath`"" })
                $exe = Join-Path $PSScriptRoot "apps\$app\target\release\$($prefixes[$app])-$($case.workload).exe"
                $identity = [ordered]@{ case = $case.id; app = $app; round = $round; warmup = $round -lt $Warmups
                    condition = $Condition; executable = $exe; arguments = $arguments }
                Write-JsonFile $identity "$prefix.started.json"
                Write-Host "Running $($case.id), round ${round}: $app ($Condition)"
                $process = $null
                $probe = $null
                $clock = [Diagnostics.Stopwatch]::StartNew()
                try {
                    if ($null -ne $case.input -and
                        (Get-FileHash -LiteralPath $case.input.path).Hash -cne $case.input.sha256) {
                        throw 'Editor input changed after the manifest was captured.'
                    }
                    $start = @{ FilePath = $exe; WorkingDirectory = (Split-Path $exe); PassThru = $true
                        RedirectStandardOutput = "$prefix.stdout.txt"; RedirectStandardError = "$prefix.stderr.txt" }
                    if ($arguments.Count) { $start.ArgumentList = $arguments }
                    if ($null -ne $probeExe) { $probe = Start-Probe $probeExe $prefix }
                    $clock.Restart()
                    $launchQpc = [Diagnostics.Stopwatch]::GetTimestamp()
                    $process = Start-Process @start
                    $identity.pid = $process.Id
                    if ($null -ne $probe) { Send-Probe $probe "launch $($process.Id) $launchQpc" }
                    $visible = $null
                    $geometry = $null
                    $earlyCpu = $null
                    do {
                        $process.Refresh()
                        if ($process.HasExited) { throw "$app exited before the observation boundary (code $($process.ExitCode))." }
                        if ($null -eq $earlyCpu -and $clock.Elapsed.TotalMilliseconds -ge 5000) {
                            $earlyValue = $process.TotalProcessorTime.TotalMilliseconds
                            $earlyCpu = Read-EarlyCpu $process.Id $clock.Elapsed.TotalMilliseconds $earlyValue
                        }
                        if ($null -eq $visible -and $process.MainWindowHandle -ne 0 -and
                            [CompareWindow]::IsWindowVisible($process.MainWindowHandle)) {
                            $visible = $clock.Elapsed.TotalMilliseconds
                            $geometry = Read-Window $process.MainWindowHandle
                            if (($Condition -eq 'quiet' -or $null -ne $probe) -and
                                -not [CompareWindow]::SetForegroundWindow($process.MainWindowHandle)) {
                                throw 'Windows rejected the single foreground request; trial invalid.'
                            }
                            if ($null -eq $geometryExpected) { $geometryExpected = $geometry }
                            if ($geometry.dpi -ne $geometryExpected.dpi -or $geometry.monitor -ne $geometryExpected.monitor) {
                                throw 'DPI or monitor changed between trials.'
                            }
                        }
                        if ($clock.Elapsed.TotalSeconds -gt $TimeoutSeconds) { throw "$app timed out before the observation boundary." }
                        if ($null -ne $visible -and ($null -eq $contract -or (Test-Path -LiteralPath $reportPath))) { break }
                        Start-Sleep -Milliseconds 10
                    } while ($true)
                    $report = $null
                    if ($null -ne $contract) {
                        $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
                        Assert-ModelReport $report $contract $process.Id
                    }
                    $process.Refresh()
                    $boundaryMs = $clock.Elapsed.TotalMilliseconds
                    $observation = [Diagnostics.Stopwatch]::StartNew()
                    $cpu = $process.TotalProcessorTime.TotalMilliseconds
                    $workingSet = $process.WorkingSet64
                    $private = $process.PrivateMemorySize64
                    if ($null -eq $earlyCpu) {
                        Wait-Observation $clock 5000
                        $process.Refresh()
                        if ($process.HasExited) { throw "$app exited before the first-five-second CPU sample." }
                        $earlyValue = $process.TotalProcessorTime.TotalMilliseconds
                        $earlyCpu = Read-EarlyCpu $process.Id $clock.Elapsed.TotalMilliseconds $earlyValue
                    }
                    if ($earlyCpu.status -ne 'available') {
                        Write-Warning "First-five-second CPU sample was late ($($earlyCpu.elapsed_ms) ms); headline value unavailable."
                    }
                    $observationCpu = $process.TotalProcessorTime.TotalMilliseconds
                    if ($Condition -eq 'quiet' -and -not (Read-Window $process.MainWindowHandle).foreground) {
                        throw 'Quiet trials require the benchmark window in the foreground at observation start.'
                    }
                    $observation.Restart()
                    # A timed observation, not a wait for rendering completion or quiescence.
                    Wait-Observation $observation ($ObservationSeconds * 1000)
                    $process.Refresh()
                    if ($process.HasExited) { throw "$app exited during observation." }
                    $postCpu = $process.TotalProcessorTime.TotalMilliseconds - $observationCpu
                    $observedMs = $observation.Elapsed.TotalMilliseconds
                    $finalWorkingSet = $process.WorkingSet64
                    $finalPrivate = $process.PrivateMemorySize64
                    $peak = $process.PeakWorkingSet64
                    $threads = $process.Threads.Count
                    $handles = $process.HandleCount
                    $finalGeometry = Read-Window $process.MainWindowHandle
                    if ($Condition -eq 'quiet' -and -not $finalGeometry.foreground) {
                        throw 'The benchmark window lost foreground during a quiet observation.'
                    }
                    if ($finalGeometry.dpi -ne $geometry.dpi -or $finalGeometry.monitor -ne $geometry.monitor) {
                        throw 'DPI or monitor changed during a trial.'
                    }
                    $gpu = Read-GpuMemory $process.Id
                    $gpuAt = $clock.Elapsed.TotalMilliseconds
                    $footprint = Read-ProcessFootprint $process
                    $probeData = $null
                    if ($null -ne $probe) {
                        $probeData = Stop-Probe $probe $probeInput[$case.workload] $prefix
                        $probe.Dispose()
                        $probe = $null
                        if ($probeData.status -ne 'available') { Write-Warning "Probe for $app/$($case.id): $($probeData.error)" }
                    }
                    $latency = Get-ProbeLatency $probeData
                    $access = if ($case.workload -in 'table', 'editor') { Read-Accessibility $process.MainWindowHandle }
                    $probed = $null -ne $probeData -and $probeData.status -eq 'available'
                    if (-not $process.CloseMainWindow() -or -not $process.WaitForExit(10000)) {
                        throw "$app did not close normally."
                    }
                    if ($process.ExitCode -ne 0) { throw "$app exited with $($process.ExitCode)." }
                    $row = [pscustomobject][ordered]@{
                        case = $case.id; app = $app; round = $round; warmup = $round -lt $Warmups; condition = $Condition
                        boundary = $(if ($null -eq $contract) { 'window-visible' } else { 'model-done' })
                        pid = $process.Id; dpi = $geometry.dpi
                        foreground_at_visible = $geometry.foreground; foreground_after_observation = $finalGeometry.foreground
                        window_visible_ms = $visible; launch_to_boundary_ms = $boundaryMs; launch_to_boundary_cpu_ms = $cpu
                        first_tick_to_model_done_ms = $(if ($null -ne $report) { $report.first_tick_to_model_done_ms } else { $null })
                        boundary_working_set_bytes = $workingSet; boundary_private_bytes = $private
                        observation_elapsed_ms = $observedMs; observation_cpu_ms = $postCpu
                        observation_cpu_ms_per_second = $postCpu * 1000 / $observedMs
                        final_working_set_bytes = $finalWorkingSet; final_private_bytes = $finalPrivate
                        lifetime_peak_working_set_bytes = $peak
                        gpu_memory_status = $gpu.status; gpu_dedicated_bytes = $gpu.dedicated_bytes; gpu_shared_bytes = $gpu.shared_bytes
                        measurement_schema = $manifest.schema
                        first_5s_cpu_ms = $(if ($earlyCpu.status -eq 'available') { $earlyCpu.cpu_ms } else { $null })
                        first_5s_elapsed_ms = $earlyCpu.elapsed_ms
                        final_threads = $threads; final_handles = $handles
                        loaded_modules = $(if ($footprint.status -eq 'available') { $footprint.value.modules.Count } else { $null })
                        probe_status = $(if ($null -eq $probeData) { 'off' } else { $probeData.status })
                        first_frame_ms = $(if ($probed) { $probeData.first_frame_ms } else { $null })
                        content_settled_ms = $(if ($probed) { $probeData.settled_ms } else { $null })
                        input_kind = $(if ($probed -and $probeData.PSObject.Properties['latency']) { $probeData.latency.kind } else { $null })
                        input_latency_median_ms = $latency.median; input_latency_worst_ms = $latency.worst
                        input_responses = $latency.responses; input_count = $latency.inputs
                        uia_elements = $(if ($null -ne $access -and $access.status -eq 'available') { $access.value.elements } else { $null })
                    }
                    Write-JsonFile @{ result = $row; geometry = $geometry; final_geometry = $finalGeometry
                        gpu_memory = $gpu; gpu_sample_observed_ms = $gpuAt
                        first_5s = $earlyCpu; process_footprint = $footprint
                        launch_qpc = $launchQpc; probe = $probeData; accessibility = $access } "$prefix.result.json"
                    $rowsOut.Add($row)
                    $rowsOut | Export-Csv "$output\results.csv"
                    $summary = @(Get-RunSummary $rowsOut.ToArray())
                    Write-JsonFile $summary "$output\summary.json"
                    if ($summary.Count) { $summary | Export-Csv "$output\summary.csv" }
                } catch {
                    $failure = $_
                    $foreground = [CompareWindow]::GetForegroundWindow()
                    $foregroundPid = 0u
                    [void][CompareWindow]::GetWindowThreadProcessId($foreground, [ref]$foregroundPid)
                    Write-JsonFile @{ trial = $identity; error = $failure.ToString(); stack = $failure.ScriptStackTrace
                        foreground_hwnd = $foreground.ToInt64(); foreground_pid = $foregroundPid
                        observed_ms = $clock.Elapsed.TotalMilliseconds } "$prefix.failure.json"
                    throw
                } finally {
                    if ($null -ne $process) {
                        $process.Refresh()
                        if (-not $process.HasExited) {
                            Stop-Process -Id $process.Id -Force
                            $process.WaitForExit()
                        }
                        $process.Dispose()
                    }
                    if ($null -ne $probe) {
                        if (-not $probe.HasExited) { Stop-Process -Id $probe.Id -Force; $probe.WaitForExit() }
                        $probe.Dispose()
                    }
                }
            }
        }
    }
    $manifest.status = 'completed'
    $manifest.completed_trials = $rowsOut.Count
    $manifest.finished_utc = [DateTime]::UtcNow.ToString('o')
    Write-JsonFile $manifest "$output\manifest.json"
    Write-RunReport $output
    Write-Host "Report: $output\report.md"
    Write-Host "Raw trials, CSV/JSON summaries and source snapshot: $output"
    Write-Host "Condition: $Condition. Screen times are DWM present times, not physical display."
} catch {
    if ($null -ne $manifest) {
        if ($manifest.status -eq 'completed') {
            $manifest.reporting_error = $_.ToString()
            Write-JsonFile $manifest "$output\manifest.json"
            throw
        }
        $manifest.status = 'failed'
        $manifest.failure = $_.ToString()
        Write-JsonFile $manifest "$output\manifest.json"
        Write-RunReport $output
        Write-Host "Failed run retained at $output"
    }
    throw
} finally {
    Pop-Location
}
