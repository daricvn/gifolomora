param(
  [Parameter(Mandatory)][string]$CpuExe,
  [Parameter(Mandatory)][string]$GpuExe,
  [Parameter(Mandatory)][string]$OutputDirectory,
  [ValidateRange(1, 100)][int]$Pairs = 15,
  [string]$InputImage,
  [switch]$KeepOriginal,
  [ValidateRange(1, 100)][int]$Repeats = 1,
  [ValidateRange(1, 3600)][int]$TimeoutSeconds = 600
)

$ErrorActionPreference = 'Stop'
$cpu = (Resolve-Path -LiteralPath $CpuExe).Path
$gpu = (Resolve-Path -LiteralPath $GpuExe).Path
$out = [IO.Path]::GetFullPath($OutputDirectory)
$inputPath = if ($InputImage) { (Resolve-Path -LiteralPath $InputImage).Path }
New-Item -ItemType Directory -Path $out -Force | Out-Null
if ((Get-ChildItem -LiteralPath $out -Force | Measure-Object).Count -ne 0) {
  throw 'Output directory must be empty.'
}

function Invoke-JobRun([string]$exe, [string]$model, [string]$backend, [int]$pair) {
  $result = Join-Path $out "$model-$pair-$backend.json"
  $start = [Diagnostics.ProcessStartInfo]::new($exe)
  $start.UseShellExecute = $false
  $start.CreateNoWindow = $true
  $start.EnvironmentVariables['UPSCALE_BENCHMARK_RESULT'] = $result
  $start.EnvironmentVariables['UPSCALE_BENCHMARK_MODEL'] = $model
  $start.EnvironmentVariables['UPSCALE_BENCHMARK_REPEATS'] = "$Repeats"
  $start.EnvironmentVariables['UPSCALE_BENCHMARK_CPU'] = if ($backend -eq 'cpu' -and $cpu -eq $gpu) { '1' } else { '0' }
  $start.EnvironmentVariables['UPSCALE_BENCHMARK_KEEP_ORIGINAL'] = if ($KeepOriginal) { '1' } else { '0' }
  if ($inputPath) { $start.EnvironmentVariables['UPSCALE_BENCHMARK_INPUT'] = $inputPath }
  $process = [Diagnostics.Process]::Start($start)
  if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
    $process.Kill()
    $process.WaitForExit()
    throw "Timed out: $model pair $pair $backend"
  }
  if ($process.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $result)) {
    $details = if (Test-Path -LiteralPath "$result.progress") {
      Get-Content -Raw -LiteralPath "$result.progress"
    }
    throw "Benchmark failed: $model pair $pair $backend, exit $($process.ExitCode)`n$details"
  }
  $data = Get-Content -Raw -LiteralPath $result | ConvertFrom-Json
  if ($data.model -ne $model -or $data.first_us -le 0 -or
      @($data.repeated_us).Count -ne $Repeats -or
      @($data.repeated_us | Where-Object { $_ -le 0 }).Count -ne 0) {
    throw "Invalid benchmark result: $result"
  }
  return $data
}

function Get-Percentile($values, [double]$fraction) {
  $sorted = @($values | Sort-Object)
  $index = ($sorted.Count - 1) * $fraction
  $low = [int][Math]::Floor($index)
  $high = [int][Math]::Ceiling($index)
  return $sorted[$low] + ($index - $low) * ($sorted[$high] - $sorted[$low])
}

$manifest = @{
  pairs = $Pairs
  input_image = $inputPath
  keep_original = [bool]$KeepOriginal
  reused_jobs_per_process = $Repeats
  cpu_exe = $cpu
  gpu_exe = $gpu
  cpu_exe_sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $cpu).Hash
  gpu_exe_sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $gpu).Hash
  native_sha256 = @{}
  note = 'Confirm provider placement separately on the same host.'
}
foreach ($backend in @('cpu', 'gpu')) {
  $folder = Split-Path -Parent $(if ($backend -eq 'cpu') { $cpu } else { $gpu })
  foreach ($name in @('gm_upscale.dll', 'onnxruntime.dll', 'DirectML.dll')) {
    $path = Join-Path $folder $name
    if (Test-Path -LiteralPath $path) {
      $manifest.native_sha256["$backend/$name"] = (Get-FileHash -LiteralPath $path).Hash
    }
  }
}
$manifest | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $out 'manifest.json')
$summary = @()
foreach ($model in @('photoM', 'illustration')) {
  $runs = @{ cpu = @(); gpu = @() }
  for ($i = 0; $i -lt $Pairs; $i++) {
    $order = if ($i % 2 -eq 0) { @('cpu', 'gpu') } else { @('gpu', 'cpu') }
    foreach ($backend in $order) {
      Write-Host "$model pair $($i + 1)/$Pairs $backend"
      $exe = if ($backend -eq 'cpu') { $cpu } else { $gpu }
      $runs[$backend] += Invoke-JobRun $exe $model $backend $i
    }
  }
  foreach ($mode in @('first_us', 'repeated_us')) {
    $cpuTimes = @($runs.cpu | ForEach-Object { $_.$mode })
    $gpuTimes = @($runs.gpu | ForEach-Object { $_.$mode })
    $cpuMedian = Get-Percentile $cpuTimes 0.5
    $gpuMedian = Get-Percentile $gpuTimes 0.5
    $summary += @{
      model = $model
      mode = $mode
      pairs = $Pairs
      qualification_sample_count_met = $Pairs -ge 15
      cpu_median_us = $cpuMedian
      gpu_median_us = $gpuMedian
      cpu_p95_us = Get-Percentile $cpuTimes 0.95
      gpu_p95_us = Get-Percentile $gpuTimes 0.95
      passes_20_percent = $gpuMedian -lt 0.8 * $cpuMedian
    }
  }
  ConvertTo-Json -InputObject $summary | Set-Content -LiteralPath (Join-Path $out 'summary.json')
}
