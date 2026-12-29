param(
  [Parameter(Mandatory = $true)]
  [ValidateSet('windows', 'android')]
  [string]$Platform,
  [string[]]$FlutterArgs = @()
)

$ErrorActionPreference = 'Stop'
$oldRuntime = $env:GM_UPSCALE_MODEL_RUNTIME
$oldGradleRuntime = $env:ORG_GRADLE_PROJECT_upscaleModelRuntime
Push-Location (Split-Path $PSScriptRoot -Parent)
try {
  $env:GM_UPSCALE_MODEL_RUNTIME = 'ON'
  $env:ORG_GRADLE_PROJECT_upscaleModelRuntime = 'true'
  $target = if ($Platform -eq 'android') { 'apk' } else { 'windows' }
  & flutter build $target --dart-define=UPSCALE_MODEL_RUNTIME=true @FlutterArgs
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} finally {
  $env:GM_UPSCALE_MODEL_RUNTIME = $oldRuntime
  $env:ORG_GRADLE_PROJECT_upscaleModelRuntime = $oldGradleRuntime
  Pop-Location
}
