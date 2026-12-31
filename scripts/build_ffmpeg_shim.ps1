# Builds windows/ffmpeg_shim/gm_shim.dll from source.
#
# Requires MSYS2 with the CLANG64 environment (mingw-w64-clang-x86_64-toolchain,
# -nasm) and an FFmpeg 6.1 dev tree (headers + libavformat.dll.a etc, plus the
# FFmpeg source checkout itself for internal headers like libavutil/internal.h
# and the generated config.h).
#
# Why clang and not gcc: the MSYS2 mingw-w64-x86_64-gcc toolchain was tried
# first and hit a reproducible GCC codegen bug ("operand type mismatch for
# `shr`") across many unrelated libavformat/libavcodec files -- not something
# to patch around file-by-file.
# Bonus: clang supports real __try/__except if a future revision wants that
# instead of the AddVectoredExceptionHandler+longjmp guard gm_shim.c uses now.
#
# Usage:
#   .\scripts\build_ffmpeg_shim.ps1 -FfmpegBuildDir C:\path\to\ffmpeg-build -FfmpegSrcDir C:\path\to\ffmpeg-src
#
#   Add -BuildFFmpeg to also run FFmpeg's own configure/make/install into
#   -FfmpegBuildDir first (GPLv3 flags per docs/architecture/ffmpeg.md, overridable via
#   -ConfigureFlags), for a from-scratch build instead of relinking against
#   libs you already built yourself.

param(
    [Parameter(Mandatory = $true)][string]$FfmpegBuildDir,
    [Parameter(Mandatory = $true)][string]$FfmpegSrcDir,
    [string]$Msys2Root = "C:\msys64",
    [string]$OutDir = "$PSScriptRoot\..\windows\ffmpeg_shim",
    [string]$BundleDir = "$PSScriptRoot\..\assets\bin\windows",
    # Runs FFmpeg's own ./configure + make + make install into $FfmpegBuildDir
    # before linking the shim. Off by default -- most shim-only iterations
    # (editing gm_shim.c) just relink against an already-built FfmpegBuildDir;
    # forcing a full FFmpeg rebuild every time would cost minutes for nothing.
    [switch]$BuildFFmpeg,
    # GPLv3 feature set (see docs/architecture/ffmpeg.md) -- keep this
    # array in sync with that doc; it's the single source of truth for which
    # codecs/filters are compiled in. Missing one here means a codec/filter
    # silently isn't there at runtime (rc=1, not a build error) -- see
    # docs/architecture/ffmpeg.md's build-config note.
    [string[]]$ConfigureFlags = @(
        "--enable-gpl", "--enable-version3",
        "--enable-libx264", "--enable-libvpx", "--enable-libaom", "--enable-libopus",
        "--enable-libfreetype", "--enable-libharfbuzz", "--enable-zlib",
        "--enable-avdevice", "--enable-ffmpeg", "--enable-ffprobe",
        "--disable-doc", "--disable-network", "--disable-debug", "--disable-autodetect"
    )
)

$ErrorActionPreference = "Stop"

$bash = Join-Path $Msys2Root "usr\bin\bash.exe"
if (-not (Test-Path $bash)) {
    throw "MSYS2 bash not found at $bash. Install MSYS2 first (https://www.msys2.org/)."
}

if ($BuildFFmpeg) {
    if (-not (Test-Path $FfmpegBuildDir)) {
        New-Item -ItemType Directory -Force -Path $FfmpegBuildDir | Out-Null
    }
    $srcDirForConfigure = Resolve-Path $FfmpegSrcDir
    $prefixDir = (Resolve-Path $FfmpegBuildDir) -replace '^([A-Za-z]):', '/$1' -replace '\\', '/'
    $flagsJoined = $ConfigureFlags -join ' '
    $configureCmd = @"
set -e
cd '$srcDirForConfigure'
# distclean first -- stale .o from a prior configure can survive a flag
# change (e.g. png encoder missing at runtime despite --enable-zlib in the
# printed config string); || true covers a never-configured checkout.
make distclean >/dev/null 2>&1 || true
./configure --target-os=mingw32 --arch=x86_64 --cc=clang \
  --enable-shared --disable-static \
  $flagsJoined \
  --pkg-config=pkgconf \
  --prefix='$prefixDir'
make -j`$(nproc)
make install
"@
    $env:MSYSTEM = "CLANG64"
    & $bash -lc $configureCmd
    if ($LASTEXITCODE -ne 0) {
        throw "FFmpeg configure/build failed (exit $LASTEXITCODE)"
    }
}

$shimDir = (New-Item -ItemType Directory -Force -Path $OutDir).FullName
$shimSrc = (Resolve-Path "$PSScriptRoot\..\windows\ffmpeg_shim").Path
$buildDir = Resolve-Path $FfmpegBuildDir
$srcDir = Resolve-Path $FfmpegSrcDir

# Paths are handed to bash, which needs /c/... style; MSYS2 bash also accepts
# the native form for -I/-L arguments, so no conversion needed here.
$cmd = @"
set -e
clang -shared -O1 -std=gnu11 -Wno-everything \
  -I'$srcDir' -I'$buildDir/include' \
  '$shimSrc'/fftools/*.c '$shimSrc'/gm_shim.c \
  -L'$buildDir/lib' -lavformat -lavcodec -lavutil -lavfilter -lavdevice -lswscale -lswresample \
  -lbcrypt -lole32 -luuid -lstrmiids -lsecur32 \
  -o '$shimDir/gm_shim.dll' -Wl,--out-implib,'$shimDir/gm_shim.lib'
"@

$env:MSYSTEM = "CLANG64"
& $bash -lc $cmd
if ($LASTEXITCODE -ne 0) {
    throw "gm_shim.dll build failed (exit $LASTEXITCODE)"
}

Write-Host "Built $shimDir\gm_shim.dll"

$assetsDir = (New-Item -ItemType Directory -Force -Path $BundleDir).FullName
$installBin = Join-Path $buildDir 'bin'
$msys2Bin = Join-Path $Msys2Root 'clang64\bin'
$objdump = Join-Path $msys2Bin 'llvm-objdump.exe'
$pending = [Collections.Generic.Queue[string]]::new()
$files = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::OrdinalIgnoreCase)
$pending.Enqueue((Join-Path $shimDir 'gm_shim.dll'))
foreach ($entry in Get-ChildItem -LiteralPath $installBin -File) {
    if ($entry.Extension -eq '.dll' -or $entry.Name -in @('ffmpeg.exe', 'ffprobe.exe')) {
        $pending.Enqueue($entry.FullName)
    }
}
while ($pending.Count) {
    $source = $pending.Dequeue()
    $name = Split-Path -Leaf $source
    if ($files.ContainsKey($name)) { continue }
    $files.Add($name, $source)
    $imports = & $objdump -p $source
    if ($LASTEXITCODE) { throw "Could not inspect imports for $name" }
    foreach ($line in $imports) {
        if ($line -notmatch '^\s*DLL Name:\s*(\S+)') { continue }
        $dependency = $Matches[1]
        if ($files.ContainsKey($dependency) -or $dependency -match '^(api-ms-|ext-ms-)') { continue }
        if (Test-Path -LiteralPath (Join-Path "$env:SystemRoot\System32" $dependency)) { continue }
        $path = Join-Path $installBin $dependency
        if (-not (Test-Path -LiteralPath $path)) { $path = Join-Path $msys2Bin $dependency }
        if (-not (Test-Path -LiteralPath $path)) { throw "$name requires missing $dependency" }
        $pending.Enqueue($path)
    }
}
foreach ($source in $files.Values) {
    Copy-Item -LiteralPath $source -Destination $assetsDir -Force
}
if ($files.ContainsKey('ffmpeg.exe')) {
    $versionInfo = & (Join-Path $assetsDir 'ffmpeg.exe') -version
    if ($LASTEXITCODE) { throw 'Bundled FFmpeg failed its version check' }
    $commit = ''
    if ((Test-Path -LiteralPath (Join-Path $srcDir '.git')) -and
        -not (git -C $srcDir status --porcelain --untracked-files=no)) {
        $commit = git -C $srcDir rev-parse HEAD
        if ($LASTEXITCODE) { throw 'Could not identify the FFmpeg checkout' }
    }
    $dllHashes = [ordered]@{}
    foreach ($name in ($files.Keys | Where-Object { $_ -like '*.dll' } | Sort-Object)) {
        $dllHashes[$name] = (Get-FileHash -LiteralPath (Join-Path $assetsDir $name)).Hash
    }
    @{
        Version = ($versionInfo[0] -split '\s+')[2]
        Configuration = ($versionInfo | Where-Object { $_ -like 'configuration:*' })
        Revision = $commit
        Libraries = $dllHashes
    } | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $assetsDir 'ffmpeg-build.json')
}
Write-Host "Synced FFmpeg and its dependencies to $assetsDir"
