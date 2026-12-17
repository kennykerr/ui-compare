#Requires -Version 7.0
<#
.SYNOPSIS
Publishes a run as the repository README.

.DESCRIPTION
Copies the files a run's report links to into report\ and writes README.md from
scripts\readme-template.md, with the report in place of {{report}}. Without -Run it takes the
newest run in results\. A run that is noisy or incomplete is refused unless -Force is given.
Local paths in the published manifest are replaced with the repository-relative form.
#>
param(
    [string]$Run,
    [switch]$Force
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$root = Split-Path $PSScriptRoot
if (-not $Run) {
    $Run = Get-ChildItem "$root\results" -Directory | Where-Object { $_.Name -match '^\d{8}-' -and (Test-Path "$($_.FullName)\report.md") } |
        Sort-Object Name | Select-Object -Last 1 -ExpandProperty FullName
    if (-not $Run) { throw 'No run with a report under results\.' }
}
$Run = (Resolve-Path -LiteralPath $Run).Path
$manifest = Get-Content "$Run\manifest.json" -Raw | ConvertFrom-Json
$report = Get-Content "$Run\report.md" -Raw
$publishable = $manifest.condition -eq 'quiet' -and $report -notmatch '\*\*Incomplete run' -and
    $report -match '!\[windows-ui compared'
if (-not $publishable -and -not $Force) {
    throw "$Run is not a complete quiet run with a scorecard. Use -Force to publish it anyway."
}

$out = "$root\report"
if (Test-Path $out) { Remove-Item $out -Recurse -Force }
New-Item -ItemType Directory $out | Out-Null

# Copy the report's own files and everything they link to, transitively.
$link = '(?<=\]\(|src="|href=")(?!https?:|#|/)[^)"/\\]+'
$pending = [Collections.Generic.Queue[string]]::new([string[]]@('report.md'))
$copied = [Collections.Generic.HashSet[string]]::new()
$runPattern = [regex]::Escape($Run)
$rootPattern = [regex]::Escape($root)
while ($pending.Count) {
    $file = $pending.Dequeue()
    if (-not (Test-Path -LiteralPath "$Run\$file") -or -not $copied.Add($file)) { continue }
    if ($file -match '\.(md|json|csv|svg)$') {
        $text = (Get-Content -LiteralPath "$Run\$file" -Raw) -replace $runPattern, 'results' -replace $rootPattern, '.'
        # JSON writes each backslash twice.
        $text = $text -replace [regex]::Escape($runPattern), 'results' -replace [regex]::Escape($rootPattern), '.'
        Set-Content -LiteralPath "$out\$file" -Value $text -NoNewline -Encoding utf8
        if ($file -like '*.md') { foreach ($m in [regex]::Matches($text, $link)) { $pending.Enqueue($m.Value) } }
    } else {
        Copy-Item -LiteralPath "$Run\$file" "$out\$file"
    }
}

$body = ($report -replace '^# [^\n]*\n+', '') -replace $link, 'report/$0'
$template = Get-Content "$PSScriptRoot\readme-template.md" -Raw
Set-Content "$root\README.md" -Value $template.Replace('{{report}}', $body.TrimEnd()) -NoNewline -Encoding utf8
Write-Host "Published $(Split-Path $Run -Leaf): $($copied.Count) files in report\, README.md updated."
