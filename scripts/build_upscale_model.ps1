param(
  [Parameter(Mandatory = $true)]
  [ValidateSet('windows', 'android')]
  [string]$Platform,
  [string[]]$FlutterArgs = @(),
  [string]$FfmpegBuildDir = ''
)

$ErrorActionPreference = 'Stop'
$oldRuntime = $env:GM_UPSCALE_MODEL_RUNTIME
$oldGradleRuntime = $env:ORG_GRADLE_PROJECT_upscaleModelRuntime
$oldDirectMl = $env:GM_VIDEO_DIRECTML_PACKAGES

function Install-VerifiedPackage($Name, $Version, $Hash, $ArchiveName, $Destination) {
  $archive = Join-Path $env:GM_VIDEO_DIRECTML_PACKAGES $ArchiveName
  if (!(Test-Path -LiteralPath $archive)) {
    $cached = Join-Path "$PSScriptRoot/../build/directml-spike" $ArchiveName
    if (Test-Path -LiteralPath $cached) {
      Copy-Item -LiteralPath $cached -Destination $archive
    } else {
      $id = $Name.ToLowerInvariant()
      Invoke-WebRequest "https://api.nuget.org/v3-flatcontainer/$id/$Version/$id.$Version.nupkg" -OutFile $archive
    }
  }
  if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $Hash) {
    throw "Unexpected SHA256 for $archive"
  }
  Expand-Archive -LiteralPath $archive -DestinationPath $Destination -Force
}
function Test-QualifiedVideoNormalizer($BuildDir, $BundleDir) {
  $manifestPath = Join-Path $BundleDir 'ffmpeg-build.json'
  if (!(Test-Path -LiteralPath $manifestPath)) { return $false }
  $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
  if ($manifest.Version -notin @('6.1.7', 'n6.1.7') -or
      $manifest.Revision -ne '64f08760e20e4b48b5278f1cc1f8829f3c198f5c') {
    return $false
  }
  $configuration = $manifest.Configuration -split '\s+'
  foreach ($flag in @('--enable-libfreetype', '--enable-libharfbuzz', '--enable-zlib',
      '--enable-libx264', '--enable-libvpx', '--enable-libaom', '--enable-libopus',
      '--disable-autodetect', '--disable-network')) {
    if ($flag -notin $configuration) { return $false }
  }
  foreach ($library in $manifest.Libraries.PSObject.Properties) {
    $name = $library.Name
    if ($name -notmatch '^[A-Za-z0-9_.+-]+\.dll$') { throw "Invalid FFmpeg library name: $name" }
    $bundled = Join-Path $BundleDir $name
    if ((Get-FileHash -LiteralPath $bundled).Hash -ne $library.Value) {
      throw "Bundled $name differs from the qualified FFmpeg build"
    }
  }
  foreach ($name in @('gm_shim.dll', 'avcodec-60.dll', 'avdevice-60.dll',
      'avfilter-9.dll', 'avformat-60.dll', 'avutil-58.dll', 'swresample-4.dll', 'swscale-7.dll')) {
    $expectedHash = $manifest.Libraries.PSObject.Properties[$name].Value
    if (!$expectedHash) { throw "Missing $name in FFmpeg build manifest" }
    if ($name -ne 'gm_shim.dll') {
      $sdk = Join-Path $BuildDir "bin\$name"
      if ((Get-FileHash -LiteralPath $sdk).Hash -ne $expectedHash) {
        throw "FFmpeg SDK and packaged $name differ. Select the matching FfmpegBuildDir."
      }
    }
  }
  return $true
}
Push-Location (Split-Path $PSScriptRoot -Parent)
try {
  $env:GM_UPSCALE_MODEL_RUNTIME = 'ON'
  $env:ORG_GRADLE_PROJECT_upscaleModelRuntime = 'true'
  if ($Platform -eq 'windows') {
    if (!$FfmpegBuildDir) {
      $patchedSdk = Join-Path (Get-Location).Path 'build/ffmpeg-6.1.7/install'
      $FfmpegBuildDir = if ((Test-Path 'assets/bin/windows/ffmpeg-build.json') -and
                           (Test-Path (Join-Path $patchedSdk 'bin/avcodec-60.dll'))) {
        $patchedSdk
      } else {
        "$PSScriptRoot\..\..\ffmpeg-build"
      }
    }
    if (Test-QualifiedVideoNormalizer $FfmpegBuildDir 'assets/bin/windows') {
      Write-Host 'Verified matching FFmpeg 6.1.7 bundle and SDK'
    }
    & "$PSScriptRoot\build_video_frame_probe.ps1" -FfmpegBuildDir $FfmpegBuildDir
    $env:GM_VIDEO_DIRECTML_PACKAGES = Join-Path (Get-Location).Path 'build/video-directml'
    New-Item -ItemType Directory -Force -Path $env:GM_VIDEO_DIRECTML_PACKAGES | Out-Null
    Install-VerifiedPackage 'Microsoft.ML.OnnxRuntime.DirectML' '1.22.0' (
      '29f9872d786236b79aa83f94482f3a17c14297e4833768d6d0ed4883ee732e60'
    ) 'onnxruntime-directml-1.22.0.zip' (Join-Path $env:GM_VIDEO_DIRECTML_PACKAGES 'ort')
    Install-VerifiedPackage 'Microsoft.AI.DirectML' '1.15.4' (
      '4e7cb7ddce8cf837a7a75dc029209b520ca0101470fcdf275c1f49736a3615b9'
    ) 'directml-1.15.4.zip' (Join-Path $env:GM_VIDEO_DIRECTML_PACKAGES 'dml')
  }
  $target = if ($Platform -eq 'android') { 'apk' } else { 'windows' }
  & flutter build $target --dart-define=UPSCALE_MODEL_RUNTIME=true @FlutterArgs
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} finally {
  $env:GM_UPSCALE_MODEL_RUNTIME = $oldRuntime
  $env:ORG_GRADLE_PROJECT_upscaleModelRuntime = $oldGradleRuntime
  $env:GM_VIDEO_DIRECTML_PACKAGES = $oldDirectMl
  Pop-Location
}
