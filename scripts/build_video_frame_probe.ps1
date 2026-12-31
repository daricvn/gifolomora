# Builds the decoder and writer against the Windows FFmpeg build.
# Runtime uses the matching FFmpeg DLLs from FfmpegBuildDir/bin.
param(
    [Parameter(Mandatory = $true)][string]$FfmpegBuildDir,
    [string]$Msys2Root = 'C:\msys64',
    [string]$OutputFile = "$PSScriptRoot\..\build\gm_frame_probe.dll",
    [switch]$MeasureDecoder
)

$ErrorActionPreference = 'Stop'
$ffmpeg = (Resolve-Path -LiteralPath $FfmpegBuildDir).Path
$clang = Join-Path $Msys2Root 'clang64\bin\clang.exe'
$shim = Join-Path $PSScriptRoot '..\windows\ffmpeg_shim'
$output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputFile)
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $output) | Out-Null

& python (Join-Path $PSScriptRoot 'generate_video_hdr_luts.py') (Split-Path -Parent $output)
if ($LASTEXITCODE -ne 0) {
    throw "Video HDR lookup table generation failed (exit $LASTEXITCODE)"
}

[string[]]$defines = if ($MeasureDecoder) { '-DGM_MEASURE_DECODER' } else { @() }
& $clang -shared -O1 -Wall -Wextra @defines "-I$ffmpeg/include" `
    (Join-Path $shim 'gm_frame_probe.c') (Join-Path $shim 'gm_frame_writer.c') `
    (Join-Path $shim 'gm_video_normalizer.c') (Join-Path $shim 'gm_video_color.c') `
    "-L$ffmpeg/lib" -lavformat -lavcodec -lavfilter -lavutil -lswscale -o $output
if ($LASTEXITCODE -ne 0) {
    throw "Video frame probe build failed (exit $LASTEXITCODE)"
}
