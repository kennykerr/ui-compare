Set-StrictMode -Version Latest

function Write-JsonFile($Value, [string]$Path) {
    $pending = "$Path.pending"
    ConvertTo-Json -InputObject $Value -Depth 12 | Set-Content -LiteralPath $pending -Encoding utf8
    [IO.File]::Move($pending, $Path, $true)
}

function Wait-Observation([Diagnostics.Stopwatch]$Clock, [int]$Milliseconds) {
    while ($Clock.Elapsed.TotalMilliseconds -lt $Milliseconds) {
        $remaining = [int][math]::Ceiling($Milliseconds - $Clock.Elapsed.TotalMilliseconds)
        if ($remaining -gt 0) { Start-Sleep -Milliseconds $remaining }
    }
}

function Assert-ModelReport($Report, $Contract, [int]$ProcessId) {
    if ($Report.workload -cne $Contract.Id -or $Report.pid -ne $ProcessId -or
        $Report.updates -ne $Contract.Updates -or $Report.checksum -cne $Contract.Checksum -or
        $Report.first_tick_to_model_done_ms -isnot [ValueType] -or
        -not [double]::IsFinite($Report.first_tick_to_model_done_ms) -or
        $Report.first_tick_to_model_done_ms -lt 0) {
        throw 'Invalid model report: workload, PID, update count, checksum or duration differs.'
    }
}

function Get-RunSummary([object[]]$Rows) {
    $metrics = @(
        'window_visible_ms', 'launch_to_boundary_ms', 'launch_to_boundary_cpu_ms',
        'first_tick_to_model_done_ms', 'boundary_working_set_bytes', 'boundary_private_bytes',
        'observation_elapsed_ms', 'observation_cpu_ms', 'observation_cpu_ms_per_second',
        'final_working_set_bytes', 'final_private_bytes', 'lifetime_peak_working_set_bytes',
        'gpu_dedicated_bytes', 'gpu_shared_bytes',
        'first_5s_cpu_ms', 'first_5s_elapsed_ms', 'final_threads', 'final_handles', 'loaded_modules',
        'first_frame_ms', 'content_settled_ms', 'input_latency_median_ms', 'input_latency_worst_ms'
    )
    $measured = @($Rows | Where-Object { -not $_.warmup })
    foreach ($group in $measured | Group-Object case, app, condition, boundary, measurement_schema) {
        foreach ($metric in $metrics) {
            $values = @($group.Group | ForEach-Object {
                if ($_.PSObject.Properties[$metric] -and $null -ne $_.$metric) { [double]$_.$metric }
            } | Sort-Object)
            $median = $minimum = $maximum = $null
            if ($values.Count) {
                $middle = [int][math]::Floor($values.Count / 2)
                $median = if ($values.Count % 2) { $values[$middle] } else {
                    ($values[$middle - 1] + $values[$middle]) / 2
                }
                $minimum = $values[0]
                $maximum = $values[-1]
            }
            [pscustomobject]@{
                case = $group.Group[0].case
                app = $group.Group[0].app
                condition = $group.Group[0].condition
                boundary = $group.Group[0].boundary
                measurement_schema = $group.Group[0].measurement_schema
                metric = $metric
                samples = $values.Count
                measured_runs = $group.Count
                median = $median
                minimum = $minimum
                maximum = $maximum
            }
        }
    }
}

function Read-ProcessFootprint([Diagnostics.Process]$Process) {
    Read-Optional {
        $Process.Refresh()
        $modules = @($Process.Modules | ForEach-Object {
            $file = Get-Item -LiteralPath $_.FileName -ErrorAction Stop
            [pscustomobject]@{
                name = $_.ModuleName; path = $_.FileName; file_bytes = $file.Length
                mapped_bytes = $_.ModuleMemorySize; version = $_.FileVersionInfo.FileVersion
            }
        } | Sort-Object path)
        [pscustomobject]@{ modules = $modules }
    }
}

function Read-EarlyCpu([int]$ProcessId, [double]$ElapsedMs, [double]$CpuMs) {
    # This rejects overshoot rather than relabeling CPU consumed over a longer interval as five seconds.
    [pscustomobject]@{
        elapsed_ms = $ElapsedMs
        cpu_ms = $CpuMs
        status = $(if ($ElapsedMs -ge 5000 -and $ElapsedMs -le 5100) { 'available' } else { 'late' })
        process_id = $ProcessId
    }
}

function Get-CodeFootprint([string]$Root) {
    foreach ($app in 'windows-ui', 'gpui', 'reactor') {
        foreach ($work in 'grid', 'graphs', 'table', 'editor') {
            $files = @(Get-ChildItem -LiteralPath "$Root\apps\$app\$work" -Recurse -Filter '*.rs' -File)
            foreach ($file in $files) {
                $relative = [IO.Path]::GetRelativePath($Root, $file.FullName)
                $lines = @(Get-Content -LiteralPath $file.FullName)
                [pscustomobject]@{
                    app = $app; workload = $work; file = $relative
                    kind = $(if ($relative -match '\\upstream\\' -and $file.Name -ne 'mod.rs') { 'vendored' }
                        elseif ($file.Name -eq 'build.rs') { 'build' } else { 'app' })
                    lines = $lines.Count
                    nonblank = @($lines | Where-Object { $_.Trim().Length }).Count
                    code = @($lines | Where-Object { $_.Trim().Length -and -not $_.TrimStart().StartsWith('//') }).Count
                    sha256 = (Get-FileHash -LiteralPath $file.FullName).Hash
                }
            }
        }
    }
    foreach ($file in Get-ChildItem -LiteralPath "$Root\shared\src" -Recurse -Filter '*.rs' -File) {
        $lines = @(Get-Content -LiteralPath $file.FullName)
        [pscustomobject]@{
            app = 'shared'; workload = 'shared'; file = [IO.Path]::GetRelativePath($Root, $file.FullName)
            kind = 'shared'; lines = $lines.Count
            nonblank = @($lines | Where-Object { $_.Trim().Length }).Count
            code = @($lines | Where-Object { $_.Trim().Length -and -not $_.TrimStart().StartsWith('//') }).Count
            sha256 = (Get-FileHash -LiteralPath $file.FullName).Hash
        }
    }
}

function Read-BuildEnvironment {
    @(Get-ChildItem Env: | Where-Object {
        $_.Name -match '^(RUSTFLAGS|CARGO_ENCODED_RUSTFLAGS|RUSTC|RUSTC_WRAPPER|RUSTC_WORKSPACE_WRAPPER|RUSTUP_TOOLCHAIN|GPUI_LEAK_DETECTION|CARGO_BUILD_.*|CARGO_PROFILE_.*|CARGO_TARGET_.*)$'
    } | Select-Object Name, Value | Sort-Object Name)
}

function Get-RuntimeFiles([string]$Release, [string[]]$Executables) {
    @(Get-ChildItem -LiteralPath $Release -File | Where-Object {
        ($_.Extension -in '.dll', '.pri', '.manifest') -or ($_.Name -in $Executables)
    })
    @(Get-ChildItem -LiteralPath $Release -Directory | Where-Object {
        $_.Name -notin 'build', 'deps', '.fingerprint', 'incremental', 'examples'
    } | Get-ChildItem -Recurse -File)
}

function Get-GridContract {
    @{ Id = 'grid-v2'; Updates = 300; Checksum = '33ce52f55e5cde5f' }
}

function Initialize-GpuMemory {
    # The first query loads the WMI performance provider for the class, which can exceed a
    # sample's timeout; do it once before any trial.
    $null = Get-CimInstance -ClassName Win32_PerfFormattedData_GPUPerformanceCounters_GPUProcessMemory `
        -Filter "Name LIKE 'pid_0_%'" -OperationTimeoutSec 60 -ErrorAction SilentlyContinue
}

function Read-GpuMemory([int]$ProcessId) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    try {
        $instances = @(Get-CimInstance -ClassName `
            Win32_PerfFormattedData_GPUPerformanceCounters_GPUProcessMemory `
            -Filter "Name LIKE 'pid_${ProcessId}_%'" -OperationTimeoutSec 5 -ErrorAction Stop |
            Where-Object { $_.Name.StartsWith("pid_${ProcessId}_", [StringComparison]::Ordinal) })
        if (-not $instances.Count) {
            throw "No GPU process-memory counter instance for PID $ProcessId"
        }
        [pscustomobject]@{
            status = 'available'
            error = $null
            dedicated_bytes = ($instances | Measure-Object DedicatedUsage -Sum).Sum
            shared_bytes = ($instances | Measure-Object SharedUsage -Sum).Sum
            instances = @($instances | Select-Object Name, DedicatedUsage, SharedUsage,
                TotalCommitted, Timestamp_Sys100NS)
            query_ms = $clock.Elapsed.TotalMilliseconds
        }
    } catch {
        [pscustomobject]@{
            status = 'unavailable'
            error = $_.Exception.Message
            dedicated_bytes = $null
            shared_bytes = $null
            instances = @()
            query_ms = $clock.Elapsed.TotalMilliseconds
        }
    }
}

# What a screen reader sees: the UIA control view under the window, read after measurements end.
function Read-Accessibility([IntPtr]$Handle) {
    Read-Optional {
        Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
        $root = [Windows.Automation.AutomationElement]::FromHandle($Handle)
        $walker = [Windows.Automation.TreeWalker]::ControlViewWalker
        $types = [ordered]@{}
        $elements = 0
        $stack = [Collections.Stack]::new()
        $stack.Push($root)
        while ($stack.Count -and $elements -lt 20000) {
            $element = $stack.Pop()
            $elements++
            $type = $element.Current.ControlType.ProgrammaticName -replace '^ControlType\.', ''
            $types[$type] = 1 + $(if ($types.Contains($type)) { $types[$type] } else { 0 })
            $child = $walker.GetFirstChild($element)
            while ($child) { $stack.Push($child); $child = $walker.GetNextSibling($child) }
        }
        [ordered]@{ elements = $elements; control_types = $types }
    }
}

function Read-Optional([scriptblock]$Query) {
    try {
        [ordered]@{ status = 'available'; value = (& $Query); error = $null }
    } catch {
        [ordered]@{ status = 'unavailable'; value = $null; error = $_.Exception.Message }
    }
}

function Copy-Source([string]$Directory, [string]$Destination) {
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    foreach ($item in Get-ChildItem -LiteralPath $Directory -Force) {
        if ($item.Name -in '.git', 'target', 'results', 'fixtures') { continue }
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "Source snapshot does not follow links: $($item.FullName)"
        }
        $copy = Join-Path $Destination $item.Name
        if ($item.PSIsContainer) { Copy-Source $item.FullName $copy }
        else { Copy-Item -LiteralPath $item.FullName -Destination $copy }
    }
}

function Initialize-WindowProbe {
    if ('CompareWindow' -as [type]) { return }
    Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class CompareWindow {
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int L, T, R, B; }
    [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr value);
    [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr hwnd, out Rect rect);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll")] public static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint flags);
}
'@
}

function Read-Window([IntPtr]$Handle) {
    if ($Handle -eq 0 -or -not [CompareWindow]::IsWindowVisible($Handle) -or
        [CompareWindow]::IsIconic($Handle)) {
        throw 'The benchmark window must be visible and not minimized.'
    }
    $previous = [CompareWindow]::SetThreadDpiAwarenessContext([IntPtr]-4)
    if ($previous -eq 0) { throw 'Could not set measurement thread DPI awareness.' }
    try {
        $rect = [CompareWindow+Rect]::new()
        $dpi = [CompareWindow]::GetDpiForWindow($Handle)
        if ($dpi -eq 0 -or -not [CompareWindow]::GetClientRect($Handle, [ref]$rect)) {
            throw 'Window geometry is unavailable.'
        }
        if ($rect.R -ne [math]::Round(1600 * $dpi / 96) -or
            $rect.B -ne [math]::Round(900 * $dpi / 96)) {
            throw "Client size is $($rect.R)x$($rect.B) at $dpi DPI, not 1600x900 DIP."
        }
        [pscustomobject]@{
            dpi = $dpi
            client_width = $rect.R
            client_height = $rect.B
            monitor = [CompareWindow]::MonitorFromWindow($Handle, 0).ToInt64()
            foreground = [CompareWindow]::GetForegroundWindow() -eq $Handle
        }
    } finally {
        [void][CompareWindow]::SetThreadDpiAwarenessContext($previous)
    }
}
