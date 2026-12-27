# Build the Windows app and bundle the FFmpeg DLLs beside the runner.
#
# Examples:
#   .\build_windows.ps1
#   .\build_windows.ps1 -FfmpegBuildDir ..\ffmpeg-build -FfmpegSrcDir ..\ffmpeg-src
#   .\build_windows.ps1 -FfmpegBuildDir ..\ffmpeg-build -FfmpegSrcDir ..\ffmpeg-src -BuildFFmpeg

param(
    [string]$FfmpegBuildDir,
    [string]$FfmpegSrcDir,
    [ValidateSet('Debug', 'Profile', 'Release')]
    [string]$Configuration = 'Release',
    [string]$Msys2Root = 'C:\msys64',
    [switch]$BuildFFmpeg
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$buildShim = Join-Path $root 'scripts\build_ffmpeg_shim.ps1'
$setupRuntime = Join-Path $root 'scripts\setup_windows_dev.ps1'

if ([string]::IsNullOrWhiteSpace($FfmpegBuildDir) -ne [string]::IsNullOrWhiteSpace($FfmpegSrcDir)) {
    throw 'Pass both -FfmpegBuildDir and -FfmpegSrcDir to rebuild the shim, or omit both to use existing assets/bin/windows DLLs.'
}
if ($BuildFFmpeg -and [string]::IsNullOrWhiteSpace($FfmpegBuildDir)) {
    throw '-BuildFFmpeg requires both -FfmpegBuildDir and -FfmpegSrcDir.'
}

if (-not [string]::IsNullOrWhiteSpace($FfmpegBuildDir)) {
    Write-Host '[1/4] Building gm_shim.dll and syncing FFmpeg DLLs...' -ForegroundColor Cyan
    $shimArgs = @(
        '-FfmpegBuildDir', $FfmpegBuildDir,
        '-FfmpegSrcDir', $FfmpegSrcDir,
        '-Msys2Root', $Msys2Root
    )
    if ($BuildFFmpeg) {
        $shimArgs += '-BuildFFmpeg'
    }
    & $buildShim @shimArgs
    if ($LASTEXITCODE -ne 0) {
        throw "FFmpeg shim build failed (exit $LASTEXITCODE)"
    }
} else {
    Write-Host '[1/4] Using existing FFmpeg DLLs from assets/bin/windows...' -ForegroundColor Cyan
}

Write-Host '[2/4] Resolving Flutter packages...' -ForegroundColor Cyan
& flutter pub get
if ($LASTEXITCODE -ne 0) {
    throw "flutter pub get failed (exit $LASTEXITCODE)"
}

$flutterConfig = $Configuration.ToLowerInvariant()
Write-Host "[3/4] Building Flutter Windows $Configuration..." -ForegroundColor Cyan
& flutter build windows "--$flutterConfig"
if ($LASTEXITCODE -ne 0) {
    throw "Flutter Windows build failed (exit $LASTEXITCODE)"
}

Write-Host '[4/4] Copying required FFmpeg runtime DLLs...' -ForegroundColor Cyan
& $setupRuntime -Config $Configuration
if ($LASTEXITCODE -ne 0) {
    throw "FFmpeg runtime setup failed (exit $LASTEXITCODE)"
}

$output = Join-Path $root "build\windows\x64\runner\$Configuration\gifolomora.exe"
Write-Host "Windows build ready: $output" -ForegroundColor Green
