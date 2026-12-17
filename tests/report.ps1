#Requires -Version 7.0
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\..\scripts\metrics.ps1"
. "$PSScriptRoot\..\scripts\report.ps1"

function Assert([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}
$originalCulture = [Threading.Thread]::CurrentThread.CurrentCulture
function ReportTrial([string]$Case, [string]$App, [double]$Cpu, $Memory) {
    [pscustomobject]@{
        result = [pscustomobject]@{
            case = $Case; app = $App; round = 1; warmup = $false; condition = 'quiet'
            boundary = $(if ($Case -in 'grid', 'graphs') { 'model-done' } else { 'visible' })
            measurement_schema = 6
            window_visible_ms = 1; launch_to_boundary_ms = 2; launch_to_boundary_cpu_ms = $Cpu
            first_tick_to_model_done_ms = 3; boundary_working_set_bytes = 4; boundary_private_bytes = 5
            observation_elapsed_ms = 2000; observation_cpu_ms = 6; observation_cpu_ms_per_second = 3
            final_working_set_bytes = $Memory; final_private_bytes = 8; lifetime_peak_working_set_bytes = 9
            gpu_dedicated_bytes = $null; gpu_shared_bytes = $null
        }
    }
}
$reportRoot = Join-Path ([IO.Path]::GetTempPath()) "ui-compare-report-$([guid]::NewGuid())"
$reportPath = "$reportRoot\run"
New-Item -ItemType Directory -Path $reportPath | Out-Null
try {
    $manifest = @{
        schema = 6; status = 'completed'; condition = 'quiet'; measured_rounds = 1
        observation_seconds = 2; applications = @('reactor', 'gpui', 'windows-ui')
        cases = @(
            @{ id = 'grid'; workload = 'grid'; arguments = @(); input = $null; cells = 1250 },
            @{ id = 'graphs'; workload = 'graphs'; arguments = @(); input = $null },
            @{ id = 'table'; workload = 'table'; arguments = @('--rows', '10000'); input = $null },
            @{ id = 'editor'; workload = 'editor'; arguments = @(); input = @{ path = 'C:\fixture\<script>|-1MB.txt' } }
        )
        binaries = @(
            @{ app = 'windows-ui'; file = 'ui-grid.exe'; bytes = 2097152 },
            @{ app = 'windows-ui'; file = 'support.dll'; bytes = 1048576 }
        )
    }
    Write-JsonFile $manifest "$reportPath\manifest.json"
    foreach ($case in $manifest.cases) {
        foreach ($app in $manifest.applications) {
            $cpu = switch ($app) {
                reactor { 4000 }
                gpui { 2000 }
                windows-ui { if ($case.id -eq 'graphs') { 2200 } else { 1000 } }
            }
            $memory = if ($app -eq 'windows-ui') { 64 * 1048576 } else { 128 * 1048576 }
            if ($app -eq 'windows-ui' -and $case.id -eq 'editor') { $memory = $null }
            $trial = ReportTrial $case.id $app $cpu $memory
            if ($case.id -eq 'table') {
                $trial | Add-Member probe ([pscustomobject]@{ status = 'available'; screenshot = "table-$app.png" })
                Set-Content -LiteralPath "$reportPath\table-$app.png" -Value ''
            }
            Write-JsonFile $trial "$reportPath\$($case.id)-$app.result.json"
        }
    }
    $sources = @(@{ file = 'apps\gpui\Cargo.lock'; sha256 = 'A' }, @{ file = 'shared\src\lib.rs'; sha256 = 'B' },
        @{ file = 'apps\reactor\Cargo.lock'; sha256 = 'C' }, @{ file = 'apps\windows-ui\Cargo.lock'; sha256 = 'D' })
    Write-JsonFile $sources "$reportPath\source-files.json"
    foreach ($batch in 'build-1', 'build-2') {
        New-Item -ItemType Directory -Path "$reportRoot\$batch" | Out-Null
        Write-JsonFile @{ status = 'completed'; phase = 'dev'; condition = 'quiet'
            dependencies = @{ 'windows-ui' = @{ crates = 40; proc_macros = 2 }; gpui = @{ crates = 400; proc_macros = 30 }
                reactor = @{ crates = 20; proc_macros = 1 } } } "$reportRoot\$batch\manifest.json"
        $changed = if ($batch -eq 'build-2') { 'changed' } else { 'D' }
        Write-JsonFile @($sources[0..2] + @{ file = 'apps\windows-ui\Cargo.lock'; sha256 = $changed }) "$reportRoot\$batch\source-files.json"
        @(foreach ($app in $manifest.applications) {
            $build = @{ 'windows-ui' = 10000; gpui = 20000; reactor = 30000 }[$app]
            [pscustomobject]@{ app = $app; step = 'check'; elapsed_ms = 3000; exit_code = 0; bytes = $null }
            [pscustomobject]@{ app = $app; step = 'build'; elapsed_ms = $build; exit_code = 0; bytes = 1073741824 }
            [pscustomobject]@{ app = $app; step = 'edit'; elapsed_ms = 1000; exit_code = 0; bytes = $null }
        }) | Export-Csv "$reportRoot\$batch\results.csv"
    }
    $warmup = ReportTrial grid windows-ui 999999 (999 * 1048576)
    $warmup.result.warmup = $true
    Write-JsonFile $warmup "$reportPath\warmup.result.json"
    [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
    Write-RunReport $reportPath
    $text = Get-Content "$reportPath\report.md" -Raw
    Assert ([regex]::Matches($text, '(?m)^\|---').Count -eq 6) 'Expected a scorecard, one tailored table per workload and a build table.'
    Assert ($text.IndexOf('**windows-ui**') -lt $text.IndexOf('| GPUI |')) 'windows-ui is not first in the comparison.'
    Assert ($text -match '\| 1,250 cells \| \*\*windows-ui\*\* \| 1.00 \| 0 \| n/a \|') 'CPU/memory units or warmup exclusion changed.'
    Assert ($text -notmatch 'MiB|report.html') 'The headline report uses obsolete units or HTML output.'
    Assert ($text -match 'Editor: &lt;script&gt;&#124;-1MB \| \*\*windows-ui\*\* \| n/a \| n/a \| n/a \| 3.0 \| 0 \|') 'Missing data or escaped input labels were lost.'
    Assert ($text -match '\| \*\*windows-ui\*\* \| 40 \| 2 \| 3.0 s \| 10.0 s \| 1.0 s \| 1,024 MB \|') 'Build and dependency values changed.'
    Assert ($text -match '## How measured') 'The measurement notes are missing.'
    Assert ((Get-Content "$reportPath\footprint.md" -Raw) -match 'n/a / n/a') 'Missing GPU values became zero.'
    Assert ($text -match '\| CPU time, 300 updates of a 1,250-cell grid \| \*\*1.00 s\*\* \| 2.00 s \(2.0x\) \| 4.00 s \(4.0x\) \|') 'The scorecard hides a win.'
    Assert ($text -match '\| CPU time, 150 updates of 128 graphs \| 2.20 s \| \*\*2.00 s\*\* \| 4.00 s \(1.8x\) \|') 'The scorecard hides a regression.'
    Assert ($text -match '\| First build, table app \| \*\*10.0 s\*\* \| 20.0 s \(2.0x\) \| 30.0 s \(3.0x\) \|') 'A matching build batch was not used.'
    Assert ($text -match 'fastest or smallest on \d+ of \d+ measures') 'The quiet scorecard lacks its summary.'
    Assert ($text -match '<img src="table-windows-ui.png"' -and $text -notmatch 'table-gpui.png') 'Expected one windows-ui screenshot per workload.'
    Assert (Test-Path "$reportPath\scorecard.svg") 'The scorecard chart is missing.'
    Remove-Item -LiteralPath "$reportRoot\build-1" -Recurse
    Write-RunReport $reportPath
    Assert ((Get-Content "$reportPath\report.md" -Raw) -notmatch 'First debug build') 'A build batch with different sources was used.'
    foreach ($link in [regex]::Matches($text, '\]\(([^)]+)\)')) {
        Assert (Test-Path -LiteralPath (Join-Path $reportPath $link.Groups[1].Value)) 'Report contains a dead link.'
    }
    $footprint = Get-Content "$reportPath\footprint.md" -Raw
    Assert ($footprint -match '\| 2.00 \|') 'Executable byte size was not converted to MB.'
    Assert ($footprint -match '\| windows-ui \| 1.00 \|') 'Runtime size excludes the runtime or includes sample executables.'

    $manifest.condition = 'noisy'
    Write-JsonFile $manifest "$reportPath\manifest.json"
    foreach ($file in Get-ChildItem -LiteralPath $reportPath -Filter '*.result.json') {
        $trial = Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json
        $trial.result.condition = 'noisy'
        Write-JsonFile $trial $file.FullName
    }
    Write-RunReport $reportPath
    $text = Get-Content "$reportPath\report.md" -Raw
    Assert ($text -match 'Noisy-machine dry run' -and $text -match 'Not publication-ready') 'Noisy data lacks its warning.'
    Assert ($text -notmatch 'fastest or smallest') 'Noisy data produced headline performance claims.'
    Assert ((Get-Content "$reportPath\scorecard.svg" -Raw) -match 'NOISY DRY RUN') 'An exported noisy scorecard lost its warning.'

    $manifest.condition = 'quiet'
    $manifest.status = 'failed'
    Write-JsonFile $manifest "$reportPath\manifest.json"
    Write-JsonFile @{ error = 'Fixture failure' } "$reportPath\grid-gpui.failure.json"
    Remove-Item -LiteralPath "$reportPath\grid-gpui.result.json"
    Write-RunReport $reportPath
    $text = Get-Content "$reportPath\report.md" -Raw
    Assert ($text -match 'Incomplete run: 11/12' -and $text -notmatch 'scorecard') 'Incomplete data produced performance claims.'
    Assert ($text -match '\[Failure details\]\(grid-gpui.failure.json\)') 'Failure diagnostics are not linked.'

    Assert ((Get-CaseLabel ([pscustomobject]@{ id = 'grid-v2'; workload = 'grid'; cells = 1250 })) -eq
        '1,250 cells') 'The grid label should show its size, not internal version metadata.'

    $cases = @(
        [pscustomobject]@{ id = 'table-1000'; workload = 'table'; arguments = @('--rows', '1000') },
        [pscustomobject]@{ id = 'table-100000'; workload = 'table'; arguments = @('--rows', '100000') }
    )
    $small = (ReportTrial table-1000 windows-ui 1000 0).result
    $large = (ReportTrial table-100000 windows-ui 4000 0).result
    $small.final_private_bytes = 10 * 1048576
    $large.final_private_bytes = 40 * 1048576
    $chart = Write-ScaleChart $reportPath table $cases @('windows-ui') @(Get-RunSummary @($small, $large)) 1 noisy
    $xml = [xml](Get-Content -LiteralPath "$reportPath\$chart" -Raw)
    Assert (($xml.svg.g.text.InnerText -join ' ') -match 'NOISY DRY RUN') 'An exported dry-run chart lost its warning.'
    $points = $xml.svg.g.polyline.points.Split(' ')
    Assert ($points.Count -eq 2 -and $points[0].StartsWith('60,') -and $points[1].StartsWith('690,')) `
        'Scaling chart lost a workload size or uses locale-dependent coordinates.'
    Assert ($null -eq (Write-ScaleChart $reportPath table $cases @('windows-ui') @(Get-RunSummary @($small)) 1 noisy)) `
        'Missing scaling data produced a misleading complete curve.'
} finally {
    [Threading.Thread]::CurrentThread.CurrentCulture = $originalCulture
    Remove-Item -LiteralPath $reportRoot -Recurse
}
Write-Host 'Concise Markdown, MB, complete comparisons, dry-run warnings and diagnostic links passed.'
