#Requires -Version 7.0
[CmdletBinding()]
param(
    [switch]$Run,
    [ValidateSet('windows-ui', 'gpui', 'reactor')][string[]]$Apps = @('windows-ui', 'gpui', 'reactor'),
    [ValidateSet('check', 'dev')][string]$Phase = 'dev',
    [ValidateRange(1, 10)][int]$Runs = 1,
    [ValidateRange(1, 10)][int]$Edits = 3,
    [ValidateSet('noisy', 'quiet')][string]$Condition = 'noisy',
    [string]$Notes = ''
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\metrics.ps1"
$root = Split-Path $PSScriptRoot
if (-not $Run) {
    Write-Host 'No builds run. Use -Run after reading docs\measurement.md. Fresh targets; offline dependencies required.'
    return
}
$apps = @($Apps | Select-Object -Unique)
$TablePackages = @{ 'windows-ui' = 'ui-table'; gpui = 'gpui-table'; reactor = 'reactor-table' }
$Libraries = @{ 'windows-ui' = 'windows-ui'; gpui = 'gpui'; reactor = 'windows-reactor' }
$Scope = if ($Phase -eq 'dev') {
    'check: all four samples. build: clean debug build of the table sample. edit: one-line edit to its main, then rebuild.'
} else { 'check: all four samples.' }

# Crates the library brings in (normal and build edges, Windows x64), excluding the samples.
function Read-Dependencies([string]$App) {
    $lines = @(& cargo tree -p $Libraries[$App] -e normal,build --target x86_64-pc-windows-msvc --prefix none `
        --locked --offline --manifest-path "$output\source\apps\$App\Cargo.toml" 2>$null)
    if ($LASTEXITCODE -ne 0) { throw "cargo tree failed for $App" }
    $crates = @($lines | Select-Object -Skip 1 | ForEach-Object { ($_ -replace ' \(\*\)$', '').Trim() } |
        Where-Object { $_ -and $_ -ne $lines[0].Trim() } | Sort-Object -Unique)
    [ordered]@{
        crates = $crates.Count
        proc_macros = @($crates | Where-Object { $_ -match '\(proc-macro\)' }).Count
        outside_windows_rs = @($crates | Where-Object { $_ -notmatch 'github\.com/microsoft/windows-rs' -and $_ -notmatch '^windows' }).Count
    }
}

function Measure-Cargo([string]$App, [int]$Round, [string]$Step, [string[]]$Arguments) {
    $name = "$Round-$App-$Step-$(@($rows | Where-Object { $_.app -eq $App -and $_.round -eq $Round -and $_.step -eq $Step }).Count)"
    Write-Host "$Step, round ${Round}: $App ($Condition)"
    Write-JsonFile @{ app = $App; round = $Round; step = $Step; command = @('cargo') + $Arguments } "$output\$name.started.json"
    $clock = [Diagnostics.Stopwatch]::StartNew()
    & cargo @Arguments > "$output\$name.log" 2>&1
    $elapsed = $clock.Elapsed.TotalMilliseconds
    $exitCode = $LASTEXITCODE
    $row = [pscustomobject]@{
        app = $App; round = $Round; phase = $Phase; step = $Step; condition = $Condition
        elapsed_ms = $elapsed; exit_code = $exitCode; bytes = $null
    }
    Write-JsonFile $row "$output\$name.result.json"
    $rows.Add($row)
    $rows | Export-Csv "$output\results.csv"
    if ($exitCode -ne 0) { throw "$App $Step failed. See $output\$name.log" }
}
$output = Join-Path $root ("results\build-" + (Get-Date -Format 'yyyyMMdd-HHmmss-fff'))
New-Item -ItemType Directory -Path $output | Out-Null
Copy-Source $root "$output\source"
$files = @(Get-ChildItem "$output\source" -Recurse -File | ForEach-Object {
    @{ file = [IO.Path]::GetRelativePath("$output\source", $_.FullName)
        sha256 = (Get-FileHash -LiteralPath $_.FullName).Hash }
})
Write-JsonFile $files "$output\source-files.json"
$compiler = try {
    Push-Location "$output\source"
    & rustc --version
} finally { Pop-Location }
$manifest = [ordered]@{
    status = 'running'; condition = $Condition; notes = $Notes; phase = $Phase; runs = $Runs
    applications = $apps; rustc = $compiler; build_environment = @(Read-BuildEnvironment)
    os = [Environment]::OSVersion.VersionString; logical_processors = [Environment]::ProcessorCount
    cpu = Read-Optional { Get-CimInstance Win32_Processor | Select-Object Name }
    power_plan = Read-Optional {
        $value = & powercfg /GETACTIVESCHEME
        if ($LASTEXITCODE -ne 0) { throw 'powercfg failed' }
        $value
    }
    started_utc = [DateTime]::UtcNow.ToString('o')
    scope = $Scope
    dependencies = [ordered]@{}
}
foreach ($app in $apps) { $manifest.dependencies[$app] = Read-Dependencies $app }
Write-JsonFile $manifest "$output\manifest.json"
$rows = [Collections.Generic.List[object]]::new()
try {
    Push-Location $output
    for ($round = 0; $round -lt $Runs; $round++) {
        for ($offset = 0; $offset -lt $apps.Count; $offset++) {
            $app = $apps[($round + $offset) % $apps.Count]
            $steps = if ($Phase -eq 'dev') { @('check', 'build') } else { @('check') }
            foreach ($step in $steps) {
                $target = Join-Path $output "target-$round-$app-$step"
                if (Test-Path -LiteralPath $target) { throw "Fresh target already exists: $target" }
                $scope = if ($step -eq 'check') { @('--workspace') } else { @('-p', $TablePackages[$app]) }
                $arguments = @($step, '--locked', '--offline') + $scope +
                    @('--manifest-path', "$output\source\apps\$app\Cargo.toml", '--target-dir', $target)
                Measure-Cargo $app $round $step $arguments
                if ($step -eq 'build') {
                    $rows[$rows.Count - 1].bytes = (Get-ChildItem -LiteralPath $target -Recurse -File | Measure-Object Length -Sum).Sum
                    # One-line edits to the table sample's main; each is a rebuild to a runnable app.
                    $main = "$output\source\apps\$app\table\src\main.rs"
                    $original = [IO.File]::ReadAllText($main)
                    $match = [regex]::Match($original, '(?m)^fn main\(\)[^{]*\{\r?\n')
                    if (-not $match.Success) { throw "No fn main in $main" }
                    try {
                        for ($edit = 1; $edit -le $Edits; $edit++) {
                            $edited = $original.Insert($match.Index + $match.Length, "    std::hint::black_box($edit);`n")
                            [IO.File]::WriteAllText($main, $edited)
                            Measure-Cargo $app $round 'edit' $arguments
                        }
                    } finally { [IO.File]::WriteAllText($main, $original) }
                }
                # Only this invocation's new target is removed, after its result is persisted.
                Remove-Item -LiteralPath $target -Recurse -Force
            }
        }
    }
    $manifest.status = 'completed'
} catch {
    $manifest.status = 'failed'
    $manifest.failure = $_.ToString()
    throw
} finally {
    Pop-Location
    $manifest.finished_utc = [DateTime]::UtcNow.ToString('o')
    Write-JsonFile $manifest "$output\manifest.json"
    $lines = @("# Build cost ($Phase)", '',
        "**$Condition machine; $($manifest.status).**", '',
        'Fresh targets, locked offline dependencies, existing dependency/OS caches. Not cold-download time.',
        $Scope, '',
        '| Library | Step | Runs | Median s | Range s |', '|---|---|---:|---:|---:|')
    foreach ($app in $apps) {
        foreach ($step in @($rows | Where-Object app -EQ $app | ForEach-Object step | Select-Object -Unique)) {
            $values = @($rows | Where-Object { $_.app -eq $app -and $_.step -eq $step -and $_.exit_code -eq 0 } | ForEach-Object elapsed_ms | Sort-Object)
            if (-not $values.Count) { $lines += "| $app | $step | 0 | n/a | n/a |"; continue }
            $middle = [int][math]::Floor($values.Count / 2)
            $median = if ($values.Count % 2) { $values[$middle] } else { ($values[$middle - 1] + $values[$middle]) / 2 }
            $numbers = @($median, $values[0], $values[-1] | ForEach-Object {
                ($_ / 1000).ToString('N1', [Globalization.CultureInfo]::InvariantCulture)
            })
            $lines += "| $app | $step | $($values.Count) | $($numbers[0]) | $($numbers[1])-$($numbers[2]) |"
        }
    }
    $lines += '', '| Library | Crates | Proc macros | Outside windows-rs | Debug target |', '|---|---:|---:|---:|---:|'
    foreach ($app in $apps) {
        $d = $manifest.dependencies[$app]
        $sizes = @($rows | Where-Object { $_.app -eq $app -and $null -ne $_.bytes } | ForEach-Object bytes | Sort-Object)
        $size = if ($sizes.Count) { "$(($sizes[[int][math]::Floor($sizes.Count / 2)] / 1MB).ToString('N0', [Globalization.CultureInfo]::InvariantCulture)) MB" } else { 'n/a' }
        $lines += "| $app | $($d.crates) | $($d.proc_macros) | $($d.outside_windows_rs) | $size |"
    }
    $lines += '', '[Configuration](manifest.json) | [Raw results](results.csv)',
        'Do not compare incomplete or noisy batches. Check is type-checking, not time to a runnable app.'
    Set-Content -LiteralPath "$output\report.md" -Value ($lines -join "`n") -Encoding utf8
    Write-Host "Build report: $output\report.md"
}
