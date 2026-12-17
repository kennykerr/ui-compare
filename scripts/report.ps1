#Requires -Version 7.0
param([string]$Directory)
Set-StrictMode -Version Latest
. "$PSScriptRoot\metrics.ps1"

function Escape-ReportText($Text) {
    [Net.WebUtility]::HtmlEncode([string]$Text).Replace('|', '&#124;').Replace("`r", ' ').Replace("`n", ' ')
}

function Get-ReportMetric($Summary, [string]$Case, [string]$App, [string]$Metric) {
    $values = @($Summary | Where-Object { $_.case -eq $Case -and $_.app -eq $App -and $_.metric -eq $Metric })
    if ($values.Count -gt 1) { throw 'Report mixes measurement conditions for the same case/app.' }
    if ($values.Count) { $values[0] }
}

function Format-ReportMetric($Summary, [string]$Case, [string]$App, [string]$Metric,
    [double]$Scale, [string]$Format, [int]$Expected) {
    $value = Get-ReportMetric $Summary $Case $App $Metric
    if ($null -eq $value -or -not $value.samples) { return 'n/a' }
    $text = ($value.median / $Scale).ToString($Format, [Globalization.CultureInfo]::InvariantCulture)
    if ($value.samples -ne $Expected) { $text += " (n=$($value.samples)/$Expected)" }
    $text
}

function Write-FootprintReport([string]$Path, $Manifest, $Summary, $Apps) {
    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add('# Footprint and diagnostics')
    $lines.Add('')
    $lines.Add('MB = 1,048,576 bytes. Values are measured-run medians; n/a means unavailable, not zero.')
    $lines.Add('No-input CPU can include deferred startup, rendering and caret blink. It is not proven idle.')
    $lines.Add('')
    $lines.Add('| Case | App | No-input CPU ms/s | GPU dedicated/shared MB | Threads/handles | Modules | EXE MB |')
    $lines.Add('|---|---|---:|---:|---:|---:|---:|')
    foreach ($case in $Manifest.cases) {
        foreach ($app in $Apps) {
            $values = @{}
            foreach ($metric in 'observation_cpu_ms_per_second', 'gpu_dedicated_bytes', 'gpu_shared_bytes',
                'final_threads', 'final_handles', 'loaded_modules') {
                $scale = if ($metric -like '*_bytes') { 1048576 } else { 1 }
                $format = if ($metric -eq 'observation_cpu_ms_per_second') { 'N1' } else { 'N0' }
                $values[$metric] = Format-ReportMetric $Summary $case.id $app $metric $scale $format $Manifest.measured_rounds
            }
            $exe = 'n/a'
            $prefix = if ($app -eq 'windows-ui') { 'ui' } else { $app }
            $binary = @($Manifest.binaries | Where-Object { $_.app -eq $app -and $_.file -eq "$prefix-$($case.workload).exe" })
            if ($binary.Count -eq 1) {
                $exe = ($binary[0].bytes / 1048576).ToString('N2', [Globalization.CultureInfo]::InvariantCulture)
            }
            $lines.Add("| $(Escape-ReportText (Get-CaseLabel $case)) | $app | $($values.observation_cpu_ms_per_second) | " +
                "$($values.gpu_dedicated_bytes) / $($values.gpu_shared_bytes) | " +
                "$($values.final_threads) / $($values.final_handles) | $($values.loaded_modules) | $exe |")
        }
    }
    $lines.Add('')
    $lines.Add('Working set is resident process memory; private bytes are private committed memory.')
    $lines.Add('GPU counters and DLL inventories are sampled separately, outside the CPU observation.')
    $lines.Add('Do not add these categories together. Loaded module file sizes are not resident memory.')
    $lines.Add('')
    $lines.Add('## App-local runtime')
    $lines.Add('')
    $lines.Add('| App | Runtime MB, excluding sample EXEs |')
    $lines.Add('|---|---:|')
    foreach ($app in $Apps) {
        $prefix = if ($app -eq 'windows-ui') { 'ui' } else { $app }
        $sampleExes = @('grid', 'graphs', 'table', 'editor' | ForEach-Object { "$prefix-$_.exe" })
        $bytes = 0L
        foreach ($file in $Manifest.binaries | Where-Object { $_.app -eq $app -and $_.file -notin $sampleExes }) {
            $bytes += $file.bytes
        }
        $lines.Add("| $app | $(($bytes / 1048576).ToString('N2', [Globalization.CultureInfo]::InvariantCulture)) |")
    }
    $lines.Add('')
    $lines.Add('This is the deployed build output, not a minimized installer. OS-provided DLLs are excluded.')
    $lines.Add('Required preinstalled components are not measured by this size; module paths remain in trial JSON.')
    Set-Content -LiteralPath "$Path\footprint.md" -Value ($lines -join "`n") -Encoding utf8
}

function Write-CodeSection($Lines, [string]$Path, $Apps) {
    $code = @(Get-CodeFootprint "$Path\source")
    $code | Export-Csv "$Path\code-size.csv"
    $Lines.Add('## Code per app')
    $Lines.Add('')
    $Lines.Add('Rust lines in each app, excluding blank and comment-only lines. Library code is not counted.')
    $Lines.Add('')
    $Lines.Add('| Workload | ' + (($Apps | ForEach-Object { $AppNames[$_] }) -join ' | ') + ' |')
    $Lines.Add('|---|' + ('---:|' * $Apps.Count))
    foreach ($work in 'grid', 'graphs', 'table', 'editor') {
        $cells = @(foreach ($app in $Apps) {
            $own = 0; $copied = 0
            foreach ($file in $code | Where-Object { $_.app -eq $app -and $_.workload -eq $work }) {
                if ($file.kind -eq 'vendored') { $copied += $file.code } else { $own += $file.code }
            }
            if ($copied) { "$own + $copied copied" } else { "$own" }
        })
        $Lines.Add("| $((Get-Culture).TextInfo.ToTitleCase($work)) | $($cells -join ' | ') |")
    }
    $shared = ($code | Where-Object kind -EQ shared | Measure-Object code -Sum).Sum
    $Lines.Add('')
    $Lines.Add("Workload data, models and timing are shared ($shared lines) and not counted for any app.")
    if ($code | Where-Object kind -EQ vendored) {
        $Lines.Add('GPUI has no text editor control, so its editor app builds on a copy of the example editor from')
        $Lines.Add('the same GPUI revision. windows-ui and WinUI use their own text controls.')
    }
    $Lines.Add('[Per-file counts](code-size.csv).')
    $Lines.Add('')
}

function Write-ScaleChart([string]$Path, [string]$Name, $Cases, $Apps, $Summary, [int]$Expected,
    [ValidateSet('noisy', 'quiet')][string]$Condition) {
    if ($Cases.Count -lt 2) { return }
    $metric = 'final_private_bytes'
    $scale = 1048576
    $unit = 'Private MB after observation'
    $data = @(foreach ($case in $Cases) {
        $size = switch ($case.workload) {
            table { [int]$case.arguments[1] }
            editor { if ($null -ne $case.input) { $case.input.bytes / 1048576 } }
        }
        if ($null -eq $size) { return }
        foreach ($app in $Apps) {
            $value = Get-ReportMetric $Summary $case.id $app $metric
            if ($null -eq $value -or $value.samples -ne $Expected) { return }
            [pscustomobject]@{ app = $app; size = [double]$size; value = $value.median / $scale }
        }
    })
    $sizes = @($data.size | Sort-Object -Unique)
    if ($sizes.Count -lt 2) { return }
    $maximum = ($data.value | Measure-Object -Maximum).Maximum
    if ($maximum -le 0) { return }
    $maximum *= 1.1
    $colors = @{ 'windows-ui' = '#0969da'; gpui = '#8250df'; reactor = '#9a6700' }
    $names = @{ 'windows-ui' = 'windows-ui'; gpui = 'GPUI'; reactor = 'WinUI (Reactor)' }
    $format = { param($value) ([double]$value).ToString('0.##', [Globalization.CultureInfo]::InvariantCulture) }
    $svg = [Collections.Generic.List[string]]::new()
    $svg.Add('<svg xmlns="http://www.w3.org/2000/svg" width="720" height="300" viewBox="0 0 720 300" role="img">')
    $svg.Add("<title>$unit by workload size</title>")
    $svg.Add('<rect width="720" height="300" fill="white"/><g font-family="Segoe UI, sans-serif" font-size="12" fill="#24292f">')
    $svg.Add("<text x=`"60`" y=`"22`">$unit (median; see table and ranges)</text>")
    $caption = if ($Condition -eq 'noisy') { 'NOISY DRY RUN - not publication-ready' } else { 'Quiet-machine observations' }
    $svg.Add("<text x=`"60`" y=`"40`">$caption; $Expected measured runs per app</text>")
    foreach ($tick in 0..4) {
        $y = 235 - $tick * 45
        $svg.Add("<path d=`"M60 $y H690`" stroke=`"#d0d7de`"/><text x=`"50`" y=`"$($y + 4)`" text-anchor=`"end`">$(& $format ($maximum * $tick / 4))</text>")
    }
    foreach ($size in $sizes) {
        $x = 60 + 630 * ($size - $sizes[0]) / ($sizes[-1] - $sizes[0])
        $svg.Add("<text x=`"$(& $format $x)`" y=`"255`" text-anchor=`"middle`">$(& $format $size)</text>")
    }
    $index = 0
    foreach ($app in $Apps) {
        $points = @(foreach ($point in $data | Where-Object app -EQ $app | Sort-Object size) {
            $x = 60 + 630 * ($point.size - $sizes[0]) / ($sizes[-1] - $sizes[0])
            $y = 235 - 180 * $point.value / $maximum
            "$(& $format $x),$(& $format $y)"
        })
        $svg.Add("<polyline points=`"$($points -join ' ')`" fill=`"none`" stroke=`"$($colors[$app])`" stroke-width=`"2`"/>")
        foreach ($point in $points) {
            $xy = $point.Split(',')
            $svg.Add("<circle cx=`"$($xy[0])`" cy=`"$($xy[1])`" r=`"3`" fill=`"$($colors[$app])`"/>")
        }
        $svg.Add("<text x=`"$(60 + 190 * $index)`" y=`"280`" fill=`"$($colors[$app])`">$($names[$app])</text>")
        $index++
    }
    $svg.Add('</g></svg>')
    $file = "scale-$Name.svg"
    Set-Content -LiteralPath "$Path\$file" -Value ($svg -join "`n") -Encoding utf8
    $file
}

function Get-CaseLabel($Case) {
    switch ($Case.workload) {
        grid {
            "$(([int]$Case.cells).ToString('N0', [Globalization.CultureInfo]::InvariantCulture)) cells"
        }
        graphs { '128 graphs' }
        table { "Table ($(([int]$Case.arguments[1]).ToString('N0', [Globalization.CultureInfo]::InvariantCulture)) rows)" }
        editor {
            if ($null -eq $Case.input) { 'Editor (small document)' }
            else { 'Editor: ' + [IO.Path]::GetFileNameWithoutExtension($Case.input.path) }
        }
    }
}

$AppNames = @{ 'windows-ui' = 'windows-ui'; gpui = 'GPUI'; reactor = 'WinUI' }

function Format-Number([double]$Value, [string]$Format) {
    $Value.ToString($Format, [Globalization.CultureInfo]::InvariantCulture)
}

function Get-InputBytes($Case) {
    if ($null -ne $Case.input -and $Case.input.PSObject.Properties['bytes']) { [long]$Case.input.bytes } else { 0 }
}

function Get-Median($Summary, [string]$Case, [string]$App, [string]$Metric, [int]$Expected) {
    $value = Get-ReportMetric $Summary $Case $App $Metric
    if ($null -ne $value -and $value.samples -eq $Expected) { $value.median }
}

function Get-MedianOf($Values) {
    $sorted = @($Values | Sort-Object)
    if (-not $sorted.Count) { return }
    $middle = [int][math]::Floor($sorted.Count / 2)
    if ($sorted.Count % 2) { $sorted[$middle] } else { ($sorted[$middle - 1] + $sorted[$middle]) / 2 }
}

# Build medians and dependency counts from the latest completed build batch whose app and shared
# sources match this run.
function Find-BuildCost([string]$Path, $Apps) {
    $run = "$Path\source-files.json"
    if (-not (Test-Path -LiteralPath $run)) { return }
    $own = @{}
    foreach ($file in Get-Content -LiteralPath $run -Raw | ConvertFrom-Json) { $own[$file.file] = $file.sha256 }
    $batches = @(Get-ChildItem -LiteralPath (Split-Path $Path) -Directory -Filter 'build-*' | Sort-Object Name -Descending)
    foreach ($batch in $batches) {
        $manifestPath = "$($batch.FullName)\manifest.json"
        if (-not (Test-Path -LiteralPath $manifestPath) -or -not (Test-Path -LiteralPath "$($batch.FullName)\results.csv")) { continue }
        $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
        if ($manifest.status -ne 'completed' -or $manifest.phase -ne 'dev') { continue }
        $files = @(Get-Content -LiteralPath "$($batch.FullName)\source-files.json" -Raw | ConvertFrom-Json)
        $rows = @(Import-Csv "$($batch.FullName)\results.csv" | Where-Object exit_code -EQ '0')
        $result = @{}
        foreach ($app in $Apps) {
            $scope = @("apps\$app\", 'shared\')
            $theirs = @($files | Where-Object { $file = $_.file; @($scope | Where-Object { $file.StartsWith($_) }).Count })
            $mine = @($own.Keys | Where-Object { $file = $_; @($scope | Where-Object { $file.StartsWith($_) }).Count })
            if ($theirs.Count -ne $mine.Count -or @($theirs | Where-Object { $own[$_.file] -cne $_.sha256 }).Count) { break }
            $mineRows = @($rows | Where-Object app -EQ $app)
            $step = { param($name) Get-MedianOf @($mineRows | Where-Object step -EQ $name | ForEach-Object { [double]$_.elapsed_ms }) }
            $entry = [ordered]@{ check = & $step 'check'; build = & $step 'build'; edit = & $step 'edit'
                target_bytes = Get-MedianOf @($mineRows | Where-Object bytes | ForEach-Object { [double]$_.bytes })
                dependencies = $manifest.dependencies.$app }
            if ($null -eq $entry.check) { break }
            $result[$app] = [pscustomobject]$entry
        }
        if ($result.Count -eq $Apps.Count) {
            return [pscustomobject]@{ apps = $result; batch = $batch.Name; condition = $manifest.condition }
        }
    }
}

function Get-BuildValues($Build, $Apps, [scriptblock]$Select) {
    $values = @{}
    foreach ($app in $Apps) { $values[$app] = & $Select $Build.apps[$app] }
    $values
}

function Get-DeploySize($Manifest, [string]$App, [string]$Workload) {
    $prefix = if ($App -eq 'windows-ui') { 'ui' } else { $App }
    $samples = @('grid', 'graphs', 'table', 'editor' | ForEach-Object { "$prefix-$_.exe" })
    $files = @($Manifest.binaries | Where-Object {
        $_.app -eq $App -and ($_.file -eq "$prefix-$Workload.exe" -or $_.file -notin $samples)
    })
    if (-not @($files | Where-Object file -EQ "$prefix-$Workload.exe").Count) { return }
    $bytes = 0L
    foreach ($file in $files) { $bytes += $file.bytes }
    $bytes
}

function New-Score([string]$Label, [string]$Unit, [string]$Format, [double]$Scale, $Values, $Apps, [switch]$TableOnly) {
    $scaled = @{}
    foreach ($app in $Apps) {
        if ($null -eq $Values[$app]) { return }
        $scaled[$app] = [double]$Values[$app] / $Scale
    }
    [pscustomobject]@{ label = $Label; unit = $Unit; format = $Format; values = $scaled; card = -not $TableOnly }
}

function Get-Scores($Path, $Manifest, $Summary, $Apps, $Cases) {
    $expected = $Manifest.measured_rounds
    $metric = { param($case, $name) $values = @{}; foreach ($app in $Apps) { $values[$app] = Get-Median $Summary $case.id $app $name $expected }; $values }
    $table = $Cases | Where-Object workload -EQ table | Sort-Object { [int]$_.arguments[1] } | Select-Object -Last 1
    $editor = $Cases | Where-Object { $_.workload -eq 'editor' -and $null -ne $_.input } | Sort-Object { Get-InputBytes $_ } | Select-Object -Last 1
    $grid = $Cases | Where-Object workload -EQ grid | Select-Object -First 1
    $graphs = $Cases | Where-Object workload -EQ graphs | Select-Object -First 1
    $tableLabel = if ($table) { "$(Format-Number ([int]$table.arguments[1]) 'N0')-row table" }
    $editorLabel = if ($editor -and (Get-InputBytes $editor)) { "$(Format-Number ([math]::Round((Get-InputBytes $editor) / 1048576)) 'N0') MB document" } elseif ($editor) { Get-CaseLabel $editor }
    $build = Find-BuildCost $Path $Apps
    if ($build) {
        New-Score 'Crates the library depends on' 'crates' 'N0' 1 (Get-BuildValues $build $Apps { param($b) if ($b.dependencies) { $b.dependencies.crates } }) $Apps
        New-Score 'First build, table app' 's' 'N1' 1000 (Get-BuildValues $build $Apps { param($b) $b.build }) $Apps
        New-Score 'Rebuild after a one-line edit' 's' 'N1' 1000 (Get-BuildValues $build $Apps { param($b) $b.edit }) $Apps
    }
    $size = @{}
    $work = if ($table) { 'table' } else { @($Cases.workload)[0] }
    foreach ($app in $Apps) { $size[$app] = Get-DeploySize $Manifest $app $work }
    New-Score 'App size, with the files it ships' 'MB' 'N1' 1048576 $size $Apps
    if ($editor) {
        New-Score "Time to open a $editorLabel" 'ms' 'N0' 1 (& $metric $editor content_settled_ms) $Apps
        New-Score "Typing delay, $editorLabel" 'ms' 'N0' 1 (& $metric $editor input_latency_median_ms) $Apps
        New-Score "CPU time while opening a $editorLabel" 's' 'N1' 1000 (& $metric $editor first_5s_cpu_ms) $Apps -TableOnly
    }
    if ($table) {
        New-Score "Scrolling delay, $tableLabel" 'ms' 'N0' 1 (& $metric $table input_latency_median_ms) $Apps
        New-Score "Memory, $tableLabel" 'MB' 'N0' 1048576 (& $metric $table final_private_bytes) $Apps
        New-Score "GPU memory, $tableLabel" 'MB' 'N0' 1048576 (& $metric $table gpu_dedicated_bytes) $Apps
    }
    if ($editor) {
        New-Score "Idle CPU with a $editorLabel open" '%' 'N1' 10 (& $metric $editor observation_cpu_ms_per_second) $Apps
    }
    if ($grid) { New-Score 'CPU time, 300 updates of a 1,250-cell grid' 's' 'N2' 1000 (& $metric $grid launch_to_boundary_cpu_ms) $Apps }
    if ($graphs) { New-Score 'CPU time, 150 updates of 128 graphs' 's' 'N2' 1000 (& $metric $graphs launch_to_boundary_cpu_ms) $Apps }
}

function Format-ScoreValue($Score, [double]$Value) {
    $number = Format-Number $Value $Score.format
    if ($Score.unit -eq '%') { "$number%" } else { "$number $($Score.unit)" }
}

function Format-Multiple([double]$Value, [double]$Baseline) {
    if ($Baseline -le 0) { return }
    $ratio = $Value / $Baseline
    if ($ratio -ge 10) { "$(Format-Number $ratio 'N0')x" }
    elseif ($ratio -ge 1.2) { "$(Format-Number $ratio 'N1')x" }
}

# Others are compared with windows-ui; windows-ui is compared with the best when it is not best.
function Get-ScoreMultiple($Score, [string]$App, $Apps) {
    $ui = $Score.values['windows-ui']
    if ($App -ne 'windows-ui') { return Format-Multiple $Score.values[$App] $ui }
    $best = ($Apps | ForEach-Object { $Score.values[$_] } | Measure-Object -Minimum).Minimum
    if ($best -lt $ui) { Format-Multiple $ui $best }
}

function Write-Scorecard([string]$Path, $Scores, $Apps, [string]$Caption) {
    $colors = @{ 'windows-ui' = '#0969da'; gpui = '#8c959f'; reactor = '#8c959f' }
    $width = 900
    $panelWidth = 440
    $panelHeight = 112
    $rows = [math]::Ceiling($Scores.Count / 2)
    $height = 56 + $rows * $panelHeight
    $svg = [Collections.Generic.List[string]]::new()
    $svg.Add("<svg xmlns=`"http://www.w3.org/2000/svg`" width=`"$width`" height=`"$height`" viewBox=`"0 0 $width $height`" role=`"img`">")
    $svg.Add('<title>windows-ui compared with GPUI and WinUI</title>')
    $svg.Add("<rect width=`"$width`" height=`"$height`" rx=`"8`" fill=`"white`"/>")
    $svg.Add('<g font-family="Segoe UI, sans-serif" fill="#24292f">')
    $svg.Add("<text x=`"20`" y=`"34`" font-size=`"20`" font-weight=`"600`">Shorter is better</text>")
    $svg.Add("<text x=`"$($width - 20)`" y=`"34`" font-size=`"12`" fill=`"#57606a`" text-anchor=`"end`">$(Escape-ReportText $Caption)</text>")
    for ($index = 0; $index -lt $Scores.Count; $index++) {
        $score = $Scores[$index]
        $x = 20 + ($index % 2) * ($panelWidth + 0)
        $y = 56 + [math]::Floor($index / 2) * $panelHeight
        $maximum = ($Apps | ForEach-Object { $score.values[$_] } | Measure-Object -Maximum).Maximum
        if ($maximum -le 0) { $maximum = 1 }
        $svg.Add("<text x=`"$x`" y=`"$($y + 14)`" font-size=`"14`" font-weight=`"600`">$(Escape-ReportText $score.label)</text>")
        $bar = 0
        foreach ($app in $Apps) {
            $value = $score.values[$app]
            $top = $y + 24 + $bar * 26
            $length = [math]::Max(2, 230 * $value / $maximum)
            $weight = if ($app -eq 'windows-ui') { ' font-weight="600"' } else { '' }
            $svg.Add("<text x=`"$x`" y=`"$($top + 14)`" font-size=`"13`"$weight>$($AppNames[$app])</text>")
            $svg.Add("<rect x=`"$($x + 82)`" y=`"$top`" width=`"$(Format-Number $length 'F1')`" height=`"19`" rx=`"3`" fill=`"$($colors[$app])`"/>")
            $text = (Format-ScoreValue $score $value)
            $multiple = Get-ScoreMultiple $score $app $Apps
            if ($multiple) { $text += "  ($multiple)" }
            $svg.Add("<text x=`"$(Format-Number ($x + 88 + $length) 'F1')`" y=`"$($top + 14)`" font-size=`"13`"$weight>$text</text>")
            $bar++
        }
    }
    $svg.Add('</g></svg>')
    Set-Content -LiteralPath "$Path\scorecard.svg" -Value ($svg -join "`n") -Encoding utf8
    'scorecard.svg'
}

function Get-Screenshot($Trials, [string]$Case, [string]$App) {
    $trial = $Trials | Where-Object { $_.result.case -eq $Case -and $_.result.app -eq $App } |
        Sort-Object { $_.result.round } | Select-Object -Last 1
    if ($null -eq $trial -or -not $trial.PSObject.Properties['probe'] -or $null -eq $trial.probe -or
        -not $trial.probe.PSObject.Properties['screenshot'] -or $trial.probe.screenshot -isnot [string]) { return }
    $trial.probe.screenshot
}

function Write-RunReport([string]$Path) {
    $manifest = Get-Content "$Path\manifest.json" -Raw | ConvertFrom-Json
    if ($manifest.schema -ne 6) { throw "$Path has manifest schema $($manifest.schema); the reporter reads schema 6." }
    $trials = @(Get-ChildItem -LiteralPath $Path -Filter '*.result.json' | ForEach-Object {
        $trial = Get-Content $_.FullName -Raw | ConvertFrom-Json
        $trial
    })
    $measured = @($trials | Where-Object { -not $_.result.warmup })
    $summary = @(Get-RunSummary @($trials | ForEach-Object result))
    Write-JsonFile $summary "$Path\summary.json"
    if ($summary.Count) { $summary | Export-Csv "$Path\summary.csv" }
    $expected = $manifest.cases.Count * $manifest.applications.Count * $manifest.measured_rounds
    $failures = @(Get-ChildItem -LiteralPath $Path -Filter '*.failure.json')
    $complete = $manifest.status -eq 'completed' -and $measured.Count -eq $expected -and -not $failures.Count
    foreach ($case in $manifest.cases) {
        foreach ($app in $manifest.applications) {
            if (@($measured | Where-Object { $_.result.case -eq $case.id -and $_.result.app -eq $app }).Count -ne
                $manifest.measured_rounds) { $complete = $false }
        }
    }
    $apps = @('windows-ui', 'gpui', 'reactor' | Where-Object { $_ -in $manifest.applications })
    $rounds = $manifest.measured_rounds
    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add($(if ('windows-ui' -in $apps) { '# windows-ui vs GPUI and WinUI' } else { '# UI comparison' }))
    $lines.Add('')
    $hardware = @(
        if ($manifest.PSObject.Properties['cpu'] -and $manifest.cpu.status -eq 'available') { $manifest.cpu.value.Name -replace '\(R\)|\(TM\)|\d+th Gen ', '' }
        if ($manifest.PSObject.Properties['gpu'] -and $manifest.gpu.status -eq 'available') { @($manifest.gpu.value)[0].Name }
        $dpi = @($measured | ForEach-Object { if ($_.PSObject.Properties['geometry']) { $_.geometry.dpi } }) | Select-Object -First 1
        if ($dpi) { "$dpi DPI" }
    ) -join ', '
    $when = if ($manifest.PSObject.Properties['started_utc']) { ([DateTime]$manifest.started_utc).ToString('MMM d yyyy', [Globalization.CultureInfo]::InvariantCulture) }
    $runs = if ($rounds -eq 1) { 'one run per app' } else { "median of $rounds runs per app" }
    if (-not $complete) {
        $lines.Add("**Incomplete run: $($measured.Count)/$expected recorded trials. Do not compare these results.**")
    } elseif ($manifest.condition -eq 'noisy') {
        $lines.Add("**Noisy-machine dry run; $runs. Not publication-ready.**")
    } else {
        $lines.Add(((@("Quiet machine, $runs", $hardware, $when) | Where-Object { $_ }) -join '. ') + '.')
    }
    if ($manifest.PSObject.Properties['reporting_error']) {
        $lines.Add('')
        $lines.Add('An earlier report-generation failure is retained in the manifest; these tables were regenerated.')
    }
    $lines.Add('')
    $shots = @(foreach ($work in 'grid', 'graphs', 'table', 'editor') {
        $case = $manifest.cases | Where-Object { $_.workload -eq $work -and ($work -ne 'editor' -or $null -ne $_.input) } |
            Sort-Object { if ($work -eq 'table') { [int]$_.arguments[1] } else { Get-InputBytes $_ } } | Select-Object -Last 1
        $app = if ('windows-ui' -in $apps) { 'windows-ui' } else { $apps[0] }
        $file = if ($case) { Get-Screenshot $measured $case.id $app }
        if ($file) { [pscustomobject]@{ title = (Get-Culture).TextInfo.ToTitleCase($work); file = $file } }
    })
    if ($shots.Count) {
        $lines.Add('| ' + (($shots | ForEach-Object title) -join ' | ') + ' |')
        $lines.Add('|' + (':---:|' * $shots.Count))
        $lines.Add('| ' + (($shots | ForEach-Object { "<a href=`"$($_.file)`"><img src=`"$($_.file)`" width=`"200`"></a>" }) -join ' | ') + ' |')
        $lines.Add('')
    }
    $scores = @(if ($complete -and 'windows-ui' -in $apps) { Get-Scores $Path $manifest $summary $apps $manifest.cases })
    if ($scores.Count) {
        $caption = if ($manifest.condition -eq 'noisy') { 'NOISY DRY RUN - not publication-ready' } else { "$hardware, $when" }
        $card = Write-Scorecard $Path @($scores | Where-Object card) $apps $caption
        $lines.Add("![windows-ui compared with GPUI and WinUI]($card)")
        $lines.Add('')
        $lines.Add('| | ' + (($apps | ForEach-Object { if ($_ -eq 'windows-ui') { '**windows-ui**' } else { $AppNames[$_] } }) -join ' | ') + ' |')
        $lines.Add('|---|' + ('---:|' * $apps.Count))
        foreach ($score in $scores) {
            $best = ($apps | ForEach-Object { $score.values[$_] } | Measure-Object -Minimum).Minimum
            $cells = @(foreach ($app in $apps) {
                $value = $score.values[$app]
                $text = (Format-ScoreValue $score $value)
                if ($value -eq $best) { $text = "**$text**" }
                $multiple = Get-ScoreMultiple $score $app $Apps
                if ($multiple) { $text += " ($multiple)" }
                $text
            })
            $lines.Add("| $(Escape-ReportText $score.label) | $($cells -join ' | ') |")
        }
        $lines.Add('')
        if ($manifest.condition -eq 'quiet') {
            $wins = @($scores | Where-Object { $s = $_; $s.values['windows-ui'] -le ($apps | ForEach-Object { $s.values[$_] } | Measure-Object -Minimum).Minimum }).Count
            $lines.Add("windows-ui is fastest or smallest on $wins of $($scores.Count) measures. Multiples compare each library with windows-ui, and windows-ui with the best where it is not best.")
            $lines.Add('Delays are the time from a key press or wheel turn until the change is on screen. Idle CPU is')
            $lines.Add('the share of one core used while nobody touches the app.')
            $lines.Add('')
        }
    }
    if (Test-Path -LiteralPath "$Path\source\shared\src") {
        Write-CodeSection $lines $Path $apps
    }
    $columns = @{
        grid = @(
            @{ field = 'launch_to_boundary_cpu_ms'; label = 'CPU s'; scale = 1000; format = 'N2' }
            @{ field = 'final_private_bytes'; label = 'Private MB'; scale = 1048576; format = 'N0' }
            @{ field = 'gpu_dedicated_bytes'; label = 'GPU MB'; scale = 1048576; format = 'N0' }
        )
        table = @(
            @{ field = 'content_settled_ms'; label = 'Content ms'; scale = 1; format = 'N0' }
            @{ field = 'input_latency_median_ms'; label = 'Wheel ms'; scale = 1; format = 'N0' }
            @{ field = 'first_5s_cpu_ms'; label = 'Startup CPU ms'; scale = 1; format = 'N0' }
            @{ field = 'final_private_bytes'; label = 'Private MB'; scale = 1048576; format = 'N0' }
            @{ field = 'gpu_dedicated_bytes'; label = 'GPU MB'; scale = 1048576; format = 'N0' }
        )
        editor = @(
            @{ field = 'content_settled_ms'; label = 'Content ms'; scale = 1; format = 'N0' }
            @{ field = 'input_latency_median_ms'; label = 'Key ms'; scale = 1; format = 'N0' }
            @{ field = 'first_5s_cpu_ms'; label = 'Startup CPU ms'; scale = 1; format = 'N0' }
            @{ field = 'observation_cpu_ms_per_second'; label = 'No-input CPU ms/s'; scale = 1; format = 'N1' }
            @{ field = 'final_private_bytes'; label = 'Private MB'; scale = 1048576; format = 'N0' }
        )
    }
    $columns.graphs = $columns.grid
    $names = @{ 'windows-ui' = '**windows-ui**'; gpui = 'GPUI'; reactor = 'WinUI' }
    foreach ($work in @($manifest.cases.workload | Select-Object -Unique)) {
        $title = switch ($work) {
            grid { 'Text grid: 300 updates, 10% of cells each' }
            graphs { 'Graphs: 150 updates' }
            table { 'Table: launch, then 10 wheel notches' }
            editor { 'Editor: open a document, then type 20 characters at its start' }
        }
        $lines.Add("## $title")
        $lines.Add('')
        $metrics = $columns[$work]
        $lines.Add('| Case | App | ' + (($metrics | ForEach-Object label) -join ' | ') + ' |')
        $lines.Add('|---|---|' + ('---:|' * $metrics.Count))
        foreach ($case in $manifest.cases | Where-Object workload -EQ $work) {
            foreach ($app in $apps) {
                $values = @(foreach ($metric in $metrics) {
                    Format-ReportMetric $summary $case.id $app $metric.field $metric.scale $metric.format $rounds
                })
                $lines.Add("| $(Escape-ReportText (Get-CaseLabel $case)) | $($names[$app]) | $($values -join ' | ') |")
            }
        }
        $lines.Add('')
        if ($complete) {
            $workCases = @($manifest.cases | Where-Object workload -EQ $work)
            if ($work -eq 'table') {
                $chart = Write-ScaleChart $Path $work $workCases $apps $summary $rounds $manifest.condition
                if ($chart) { $lines.Add("![Scaling by row count]($chart)"); $lines.Add('') }
            } elseif ($work -eq 'editor') {
                foreach ($kind in 'prose', 'log', 'long-line', 'unicode') {
                    $matched = @($workCases | Where-Object {
                        $null -ne $_.input -and [IO.Path]::GetFileNameWithoutExtension($_.input.path) -match "^$kind-\d+MB$"
                    })
                    $chart = Write-ScaleChart $Path "editor-$kind" $matched $apps $summary $rounds $manifest.condition
                    if ($chart) { $lines.Add("![$kind document scaling by MB]($chart)"); $lines.Add('') }
                }
            }
        }
        if ($work -eq 'editor' -and 'gpui' -in $apps) {
            $lines.Add("GPUI's editor is its shipped example, without wrapping, selection or undo. The others wrap.")
            $lines.Add('')
        }
    }
    $build = Find-BuildCost $Path $apps
    if ($build) {
        $lines.Add('## Build and dependencies')
        $lines.Add('')
        $lines.Add('| App | Crates | Proc macros | Clean check | First debug build | Edit and rebuild | Debug target |')
        $lines.Add('|---|---:|---:|---:|---:|---:|---:|')
        foreach ($app in $apps) {
            $b = $build.apps[$app]
            $d = $b.dependencies
            $seconds = { param($v) if ($null -ne $v) { "$(Format-Number ($v / 1000) 'N1') s" } else { 'n/a' } }
            $lines.Add("| $($names[$app]) | $(if ($d) { $d.crates } else { 'n/a' }) | $(if ($d) { $d.proc_macros } else { 'n/a' }) | $(& $seconds $b.check) | $(& $seconds $b.build) | $(& $seconds $b.edit) | $(if ($b.target_bytes) { "$(Format-Number ($b.target_bytes / 1048576) 'N0') MB" } else { 'n/a' }) |")
        }
        $lines.Add('')
        $note = if ($build.condition -eq 'noisy') { ' Noisy-machine build batch.' } else { '' }
        $lines.Add("Crates: the library's normal and build dependencies on Windows x64, not counting the library itself. Clean check covers all four samples; the build and edit columns use the table sample (debug).$note")
        $lines.Add('')
    }
    $accessRows = @(foreach ($work in 'table', 'editor') {
        $case = $manifest.cases | Where-Object workload -EQ $work | Select-Object -Last 1
        if ($null -eq $case) { continue }
        $cells = @(foreach ($app in $apps) {
            $trial = $measured | Where-Object { $_.result.case -eq $case.id -and $_.result.app -eq $app -and
                $_.PSObject.Properties['accessibility'] -and $null -ne $_.accessibility -and $_.accessibility.status -eq 'available' } |
                Sort-Object { $_.result.round } | Select-Object -Last 1
            if ($null -eq $trial) { 'n/a'; continue }
            $types = $trial.accessibility.value.control_types
            $roles = @($types.PSObject.Properties | Where-Object Name -NE 'Window' | Sort-Object Value -Descending | Select-Object -First 3 | ForEach-Object { "$($_.Value) $($_.Name)" })
            "$($trial.accessibility.value.elements)$(if ($roles.Count) { ': ' + ($roles -join ', ') } else { ': window only' })"
        })
        if (@($cells | Where-Object { $_ -ne 'n/a' }).Count) { "| $(Escape-ReportText (Get-CaseLabel $case)) | $($cells -join ' | ') |" }
    })
    if ($accessRows.Count) {
        $lines.Add('## Accessibility')
        $lines.Add('')
        $lines.Add('UI Automation elements a screen reader can reach, with the most common roles.')
        $lines.Add('')
        $lines.Add('| Case | ' + (($apps | ForEach-Object { $names[$_] }) -join ' | ') + ' |')
        $lines.Add('|---|' + ('---|' * $apps.Count))
        foreach ($row in $accessRows) { $lines.Add($row) }
        $lines.Add('')
    }
    $lines.Add('## How measured')
    $lines.Add('')
    $lines.Add('- Content: launch to the last visible change, from Desktop Duplication frames (DWM present times).')
    $lines.Add('- Input: SendInput to the first presented frame that shows the change. Wheel ms is to first motion.')
    $lines.Add("- No-input CPU: $($manifest.observation_seconds) s without input, starting 5 s after launch (or after the workload). Memory follows it.")
    $lines.Add('- App size: release EXE plus app-local runtime files; OS DLLs excluded. MB = 1,048,576 bytes.')
    $lines.Add('- Builds: fresh targets, locked offline dependencies, warm download cache. Rebuild inserts one statement in main.')
    $lines.Add('- Accessibility: the UIA control view under the window, read after the trial is measured.')
    $lines.Add('- Grid and graph CPU include timer waits between updates; their elapsed time is fixed by the workload.')
    $lines.Add('')
    Write-FootprintReport $Path $manifest $summary $apps
    $links = @(foreach ($link in @(
        @{ label = 'Footprint and code size'; file = 'footprint.md' },
        @{ label = 'Configuration'; file = 'manifest.json' },
        @{ label = 'All metrics'; file = 'summary.csv' },
        @{ label = 'Raw trials'; file = 'results.csv' }
    )) {
        if (Test-Path -LiteralPath (Join-Path $Path $link.file)) { "[$($link.label)]($($link.file))" }
    })
    $lines.Add($links -join ' | ')
    foreach ($failure in $failures) { $lines.Add("- [Failure details]($($failure.Name))") }
    Set-Content "$Path\report.md" ($lines -join "`n") -Encoding utf8
    $reporter = $MyInvocation.MyCommand.ScriptBlock.File
    Write-JsonFile @{ generated_utc = [DateTime]::UtcNow.ToString('o')
        reporter_sha256 = (Get-FileHash -LiteralPath $reporter).Hash
        summary_code_sha256 = (Get-FileHash -LiteralPath (Join-Path (Split-Path $reporter) 'metrics.ps1')).Hash } `
        "$Path\report-info.json"
}

if ($Directory) {
    $ErrorActionPreference = 'Stop'
    Write-RunReport (Resolve-Path -LiteralPath $Directory).Path
}
