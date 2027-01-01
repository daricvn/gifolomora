# Upscale Image model and runtime notices

## LocalSR model weights

The app packages unchanged FP32 ONNX weights from these upstream release tags:

| Display name | Artifact | Origin | SHA-256 |
|---|---|---|---|
| Photo M | `4xLocalSRPhoto_PULSE-96x12.onnx` | [localsr-models v1](https://github.com/HerRei/localsr-models/releases/tag/v1) | `a92c365274bd92456ec9a133933727806ce5fabf5d0066948f4bcb2b5be3e82c` |
| Illustration | `4xLocalSRIllustration_PULSE-64x8.onnx` | [localsr-models v2](https://github.com/HerRei/localsr-models/releases/tag/v2) | `58c6ba9d0e2cacd75b32061f1ef7be59d885a68f683a1d0a650bc1414f90d036` |

The hashes match the `SHA256SUMS` files at the corresponding release tags. No model-file modifications were made. The weights are licensed CC BY 4.0. Attribution: “LocalSR models by Hermes Reisner”, https://github.com/HerRei/localsr-models. The license text is bundled as `assets/licenses/LOCALSR_CC_BY_4.0.txt`. This attribution does not imply endorsement. No additional restrictions are imposed.

Upstream model code is MIT licensed; this app does not bundle or copy upstream code.

## ONNX Runtime

Runtime integration targets ONNX Runtime 1.22.0. The MIT license and matching upstream third-party notices are included as `assets/licenses/ONNXRUNTIME_LICENSE.txt` and `assets/licenses/ONNXRUNTIME_THIRD_PARTY_NOTICES.txt`. The notice files were retrieved from the `v1.22.0` source tag.

| Native artifact | Upstream package | SHA-256 |
|---|---|---|
| `native/upscale/windows/onnxruntime.dll` | official `onnxruntime-win-x64-1.22.0.zip` | `579b636403983254346a5c1d80bd28f1519cd1e284cd204f8d4ff41f8d711559` |
| `native/upscale/windows/onnxruntime.lib` | same | `ab00cba665b186c0d29df9c575d34fd2bcc8f9b9ecae997f81610d07b2fc8ebc` |
| Android `arm64-v8a/libonnxruntime.so` | Maven `onnxruntime-android:1.22.0` AAR | `999ecfdb5b5a13e4097487773b6d71ce8a075408a237daab072e8f5e817bd78e` |
| Android `armeabi-v7a/libonnxruntime.so` | same | `2ca20b18eecc56d066018b4c741dbeaeb2627187e1277b63682377ade6608b39` |
| Android `x86/libonnxruntime.so` | same | `569eb4f19cfd11a6248c5019b509cd731444cbe85e74d72bdec4a743b245bea1` |
| Android `x86_64/libonnxruntime.so` | same | `e3e67500ac56271802355bad3a46dcfcb90ce6392d9c4793b5a2c48da0d2a4e9` |

The runtime archives were downloaded from the official ONNX Runtime v1.22.0 GitHub release and Maven Central coordinates. `native/upscale/CMakeLists.txt` links the C++ adapter against these exact ABI binaries. Model inference is enabled by default in standard builds. Use `scripts/build_upscale_model.ps1 -Platform windows` or `-Platform android` for an explicit model-enabled build. Build classic packages with `scripts/build_classic.ps1 -Platform windows` or `-Platform android`. The classic script temporarily omits model assets from `pubspec.yaml` and excludes the native adapter and runtime. Run it separately from other Flutter commands in this checkout.

The standard Windows x64 model build ships one ONNX Runtime with both DirectML and CPU inference. Opaque images can use DirectML on compatible hardware adapters. Jobs use CPU when DirectML is unavailable, an input has transparency or Software preview rendering is enabled. Set `GM_UPSCALE_DIRECTML=OFF` for a CPU-only development build. The build uses the official NuGet packages [Microsoft.ML.OnnxRuntime.DirectML 1.22.0](https://www.nuget.org/packages/Microsoft.ML.OnnxRuntime.DirectML/1.22.0) and [Microsoft.AI.DirectML 1.15.4](https://www.nuget.org/packages/Microsoft.AI.DirectML/1.15.4). The license terms, code license and notices are in `assets/licenses/DIRECTML_LICENSE.txt`, `DIRECTML_CODE_LICENSE.txt` and `DIRECTML_THIRD_PARTY_NOTICES.txt`.
The DirectML-enabled ONNX Runtime package's own license and third-party notices are bundled as `assets/licenses/ONNXRUNTIME_DIRECTML_LICENSE.txt` and `ONNXRUNTIME_DIRECTML_THIRD_PARTY_NOTICES.txt`.

| DirectML build artifact | SHA-256 |
|---|---|
| `windows-directml/onnxruntime.dll` | `95366724919f4e95ecc60010912ed538ad9804b6683fbd0aad389749102834b9` |
| `windows-directml/onnxruntime.lib` | `c322f92e38e117147be6a87e6be7293de0105b9291120c9ac168201e7c1e8c0b` |
| `windows-directml/DirectML.dll` | `9c9e6d822561c6c41b90e6994b3e8857cf1d66dbfb1e0c4c799c7c89b4e92da1` |
| `include/dml_provider_factory.h` | `e0eca38f176d314e2612480db3d719407dd072fdd001cc0bea12d4fefca639cf` |
| `include/DirectML.h` | `3daeed73aa64905c07b6f5394c7b45eabf0ac17bbca54b1584c871e03e4f54ad` |
| `include/DirectMLConfig.h` | `2363f2f6cf6b4a8fbebd266d295e09ba43d6d4722c981afe7454917d1e927d7a` |

See [release checks and measurements](upscale-image-verification.md) for tested configurations and remaining device checks.

## FFmpeg source

The [bundled notice](../assets/licenses/FFMPEG_NOTICE.txt) points to the [public repository](https://github.com/daricvn/gifolomora). The [v1.0.1](https://github.com/daricvn/gifolomora/tree/v1.0.1) and [release](https://github.com/daricvn/gifolomora/tree/release) trees contain the Windows build script and shim. The [alpha-build tree](https://github.com/daricvn/gifolomora/tree/alpha-build) lacks that script. On 2026-12-29 none of these three releases listed a separate FFmpeg source archive. No matching public tag was available for this development build. Repository availability alone cannot verify exact corresponding source.

For each download, publish a link beside the binary to its tagged app source and a downloadable matching source bundle. Include the exact FFmpeg and linked GPL dependency revisions, local changes, configuration and build scripts. Check that both links work without authentication before publishing. Do not point new binaries at prior release tags. See [GPLv3 section 6](https://www.gnu.org/licenses/gpl-3.0.html#section6).

* Windows uses FFmpeg n6.0 with [build flags](../scripts/build_ffmpeg_shim.ps1) and [shim sources](../windows/ffmpeg_shim/). The local test copy of `gm_shim.dll` has SHA-256 `4d8b8e290aece17b8727131a1d2aaca3f39ea7e8e1e79d281572575697c10475`. The local DLLs are ignored by Git. Preserve source revisions for these binaries separately.
* Android uses [com.antonkarpenko:ffmpeg-kit-full-gpl:2.1.0](https://repo.maven.apache.org/maven2/com/antonkarpenko/ffmpeg-kit-full-gpl/2.1.0/) with AAR SHA-256 `1bc9eacf25efee0894f1e3ff1e3c3f13718a50a64b81ec61399d7c1dc65d3cda`. Include the [vendored plugin](../packages/ffmpeg_kit_flutter_new/) and verify the matching native sources and patches from the [project linked by its POM](https://github.com/sk3llo/ffmpeg-kit-flutter).

Upscale Image reuses FFmpeg filters. No additional scaling library is required.

## Reproduction

Model files are fetched from the release URLs above and checked with `Get-FileHash <file> -Algorithm SHA256` (or `sha256sum <file>`). Their exact SHA-256 values match the release `SHA256SUMS` manifests and are recorded in the table. Runtime files were checked with the same command; hashes are recorded above. Flutter packages every file in `assets/models/` through the `pubspec.yaml` asset declaration. Keep the downloaded model files byte-for-byte unchanged.
