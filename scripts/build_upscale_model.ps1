param(
  [Parameter(Mandatory = $true)]
  [ValidateSet('windows', 'android')]
  [string]$Platform,
  [switch]$DirectML,
  [string[]]$FlutterArgs = @()
)

$ErrorActionPreference = 'Stop'
if ($DirectML -and $Platform -ne 'windows') {
  throw 'DirectML is available only for Windows x64 builds.'
}
$oldRuntime = $env:GM_UPSCALE_MODEL_RUNTIME
$oldDirectML = $env:GM_UPSCALE_DIRECTML
$oldGradleRuntime = $env:ORG_GRADLE_PROJECT_upscaleModelRuntime
Push-Location (Split-Path $PSScriptRoot -Parent)
try {
  $env:GM_UPSCALE_MODEL_RUNTIME = 'ON'
  if ($DirectML) { $env:GM_UPSCALE_DIRECTML = 'ON' }
  $env:ORG_GRADLE_PROJECT_upscaleModelRuntime = 'true'
  $target = if ($Platform -eq 'android') { 'apk' } else { 'windows' }
  & flutter build $target --dart-define=UPSCALE_MODEL_RUNTIME=true @FlutterArgs
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} finally {
  $env:GM_UPSCALE_MODEL_RUNTIME = $oldRuntime
  $env:GM_UPSCALE_DIRECTML = $oldDirectML
  $env:ORG_GRADLE_PROJECT_upscaleModelRuntime = $oldGradleRuntime
  Pop-Location
}
