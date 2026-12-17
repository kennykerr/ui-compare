Set-StrictMode -Version Latest

# The probe watches composed desktop frames for one trial; see probe\src\main.rs for its protocol.

function Read-ProbeLine([Diagnostics.Process]$Process, [int]$TimeoutMs) {
    $line = $Process.StandardOutput.ReadLineAsync()
    if (-not $line.Wait($TimeoutMs)) { throw "Probe did not answer within $TimeoutMs ms." }
    $line.Result
}

function Start-Probe([string]$Exe, [string]$Prefix) {
    $info = [Diagnostics.ProcessStartInfo]::new($Exe)
    $info.ArgumentList.Add($Prefix)
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $process = [Diagnostics.Process]::Start($info)
    $ready = Read-ProbeLine $process 10000
    if ($ready -cne 'ready') { throw "Probe did not start: $ready $($process.StandardError.ReadToEnd())" }
    $process
}

function Send-Probe([Diagnostics.Process]$Process, [string]$Command) {
    $Process.StandardInput.WriteLine($Command)
    $Process.StandardInput.Flush()
}

# Runs the optional input phase, then stops the probe and returns its observations.
function Stop-Probe([Diagnostics.Process]$Process, [string]$Latency, [string]$Prefix) {
    if ($Latency) {
        Send-Probe $Process "latency $Latency"
        $done = Read-ProbeLine $Process 180000
        if ($done -cne 'done') { throw "Probe input phase failed: $done" }
    }
    Send-Probe $Process 'stop'
    if (-not $Process.WaitForExit(30000)) { throw 'Probe did not exit.' }
    if ($Process.ExitCode -ne 0) { throw "Probe failed: $($Process.StandardError.ReadToEnd())" }
    Get-Content -LiteralPath "$Prefix.probe.json" -Raw | ConvertFrom-Json
}

function Get-ProbeLatency($Probe) {
    $none = [pscustomobject]@{ median = $null; worst = $null; responses = 0; inputs = 0 }
    if ($null -eq $Probe -or -not $Probe.PSObject.Properties['latency']) { return $none }
    $all = @($Probe.latency.samples_ms)
    $values = @($all | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ } | Sort-Object)
    if (-not $values.Count -or $values.Count -ne $all.Count) {
        $none.responses = $values.Count
        $none.inputs = $all.Count
        return $none
    }
    $middle = [int][math]::Floor($values.Count / 2)
    [pscustomobject]@{
        median = $(if ($values.Count % 2) { $values[$middle] } else { ($values[$middle - 1] + $values[$middle]) / 2 })
        worst = $values[-1]
        responses = $values.Count
        inputs = $all.Count
    }
}
