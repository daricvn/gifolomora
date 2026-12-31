param(
  [Parameter(Mandatory)] [string]$Baseline,
  [Parameter(Mandatory)] [string]$Candidate,
  [Parameter(Mandatory)] [string]$Fixtures,
  [Parameter(Mandatory)] [string]$Reports,
  [ValidateSet('480x270', '854x480', '1280x720', 'short')]
  [string[]]$Cases = @('480x270', '854x480', '1280x720', 'short'),
  [ValidateRange(1, 20)] [int]$Pairs = 5
)

$ErrorActionPreference = 'Stop'
$executables = @{
  baseline = (Resolve-Path -LiteralPath $Baseline).Path
  candidate = (Resolve-Path -LiteralPath $Candidate).Path
}
$fixtureRoot = (Resolve-Path -LiteralPath $Fixtures).Path
$reportRoot = (New-Item -ItemType Directory -Path (Join-Path $Reports (
  'studio-' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff')
))).FullName
$actions = @('apply', 'mp4', 'webm', 'gif')

function Invoke-Studio($Engine, $Fixture, $Run, $Mode) {
  $report = Join-Path $reportRoot "$Run-$Engine.json"
  $arguments = @(('"{0}"' -f $Fixture), ('"{0}"' -f $report), '0', $Mode)
  $process = Start-Process -FilePath $executables[$Engine] -WindowStyle Hidden `
    -WorkingDirectory (Split-Path -Parent $executables[$Engine]) `
    -ArgumentList $arguments `
    -PassThru
  try {
    if (!$process.WaitForExit(3600000)) {
      $process.Kill()
      throw "Studio run timed out. Report path $report"
    }
    if ($process.ExitCode -ne 0 -or !(Test-Path -LiteralPath $report)) {
      throw "Studio run failed with exit code $($process.ExitCode). Report path $report"
    }
    return (Get-Content -LiteralPath $report -Raw | ConvertFrom-Json).actions
  } finally {
    $process.Dispose()
  }
}

function Compare-Output($Expected, $Actual, $Run, $Device) {
  foreach ($action in $actions) {
    $expectedAction = $Expected.$action
    $actualAction = $Actual.$action
    if (!$expectedAction -or !$actualAction -or $actualAction.elapsedMs -le 0 -or
        $Device -notin $actualAction.phases -or
        ($actualAction.phases -join ',') -ne ($expectedAction.phases -join ',')) {
      throw "Missing timing or different device phases in $Run $action"
    }
    foreach ($key in @('width', 'height', 'durationMs', 'audio')) {
      if ($actualAction.$key -ne $expectedAction.$key) {
        throw "Different $key in $Run $action"
      }
    }
  }
}

$summary = [ordered]@{}
$passed = $true
foreach ($fixtureCase in $Cases) {
  $fixture = (Resolve-Path -LiteralPath (Join-Path $fixtureRoot "$fixtureCase.mp4")).Path
  $device = if ($fixtureCase -eq '1280x720') { 'gpu' } else { 'cpu' }
  $mode = if ($device -eq 'gpu') { 'studio-actions-gpu' } else { 'studio-actions' }
  $coldBaseline = Invoke-Studio baseline $fixture "$fixtureCase-cold" $mode
  $coldCandidate = Invoke-Studio candidate $fixture "$fixtureCase-cold" $mode
  Compare-Output $coldBaseline $coldCandidate "$fixtureCase-cold" $device
  $ratios = @{}
  foreach ($action in $actions) { $ratios[$action] = @() }
  for ($pair = 1; $pair -le $Pairs; $pair++) {
    $run = "$fixtureCase-pair-$pair"
    if ($pair % 2 -eq 1) {
      $reference = Invoke-Studio baseline $fixture $run $mode
      $trial = Invoke-Studio candidate $fixture $run $mode
    } else {
      $trial = Invoke-Studio candidate $fixture $run $mode
      $reference = Invoke-Studio baseline $fixture $run $mode
    }
    Compare-Output $coldBaseline $reference $run $device
    Compare-Output $reference $trial $run $device
    foreach ($action in $actions) {
      $ratios[$action] += $trial.$action.elapsedMs / $reference.$action.elapsedMs
    }
    Write-Host "Completed $run"
  }
  $summary[$fixtureCase] = [ordered]@{}
  foreach ($action in $actions) {
    $ordered = @($ratios[$action] | Sort-Object)
    $middle = [int][Math]::Floor($ordered.Count / 2)
    $median = if ($ordered.Count % 2 -eq 1) { $ordered[$middle] } else {
      ($ordered[$middle - 1] + $ordered[$middle]) / 2
    }
    $actionPassed = if ($fixtureCase -eq 'short') { $median -le 1.05 } else {
      $median -lt 0.80
    }
    $summary[$fixtureCase][$action] = @{
      coldBaselineMs = $coldBaseline.$action.elapsedMs
      coldCandidateMs = $coldCandidate.$action.elapsedMs
      pairedRatios = $ratios[$action]
      medianRatio = $median
      passed = $actionPassed
    }
    $passed = $passed -and $actionPassed
  }
  $summary | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $reportRoot 'summary.json')
}

Write-Host "Studio comparisons saved in $reportRoot"
if (!$passed) { exit 1 }
