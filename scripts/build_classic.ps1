param(
  [Parameter(Mandatory = $true)]
  [ValidateSet('windows', 'android')]
  [string]$Platform,
  [string[]]$FlutterArgs = @()
)

$ErrorActionPreference = 'Stop'
$oldRuntime = $env:GM_UPSCALE_MODEL_RUNTIME
$oldGradleRuntime = $env:ORG_GRADLE_PROJECT_upscaleModelRuntime
$pubspecPath = Join-Path $PSScriptRoot '..\pubspec.yaml'
$pubspecPath = [IO.Path]::GetFullPath($pubspecPath)
$original = [IO.File]::ReadAllText($pubspecPath)
$filtered = [regex]::Replace($original, '(?m)^\s+- assets/models/\r?\n', '')
if ($filtered -eq $original) { throw 'Could not find assets/models/ in pubspec.yaml' }

Push-Location (Split-Path $pubspecPath -Parent)
try {
  [IO.File]::WriteAllText($pubspecPath, $filtered)
  $env:GM_UPSCALE_MODEL_RUNTIME = 'OFF'
  $env:ORG_GRADLE_PROJECT_upscaleModelRuntime = 'false'
  $target = if ($Platform -eq 'android') { 'apk' } else { 'windows' }
  & flutter build $target --dart-define=UPSCALE_MODEL_RUNTIME=false @FlutterArgs
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} finally {
  [IO.File]::WriteAllText($pubspecPath, $original)
  $env:GM_UPSCALE_MODEL_RUNTIME = $oldRuntime
  $env:ORG_GRADLE_PROJECT_upscaleModelRuntime = $oldGradleRuntime
  Pop-Location
}
