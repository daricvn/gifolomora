import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/logger.dart';
import 'ffmpeg/ffmpeg_backend.dart';
import 'ffmpeg/ffmpeg_factory.dart';
import 'ffmpeg/ffmpeg_service.dart';
import 'files/export_service.dart';
import 'files/png_file_service.dart';
import 'files/image_file_service.dart';
import 'upscale/model_runner.dart';
import 'upscale/upscale_engine.dart';
import '../../features/upscale_image/model/upscale_models.dart';
import 'files/temp_file_service.dart';
import 'permissions/permission_service.dart';
import 'recents/recents_service.dart';
import 'record/native_window_channel.dart';
import 'record/record_settings_service.dart';
import 'png_optimizer.dart';

// ── FFmpeg ─────────────────────────────────────────────────────────────────────

final ffmpegBackendProvider = Provider<FfmpegBackend>((ref) {
  final backend = FfmpegFactory.create();
  ref.onDispose(backend.dispose);
  return backend;
}, name: 'ffmpegBackendProvider');

final tempFileServiceProvider = Provider<TempFileService>(
  (_) => TempFileService(),
  name: 'tempFileServiceProvider',
);

final ffmpegServiceProvider = Provider<FfmpegService>(
  (ref) => FfmpegService(
    ref.watch(ffmpegBackendProvider),
    ref.watch(tempFileServiceProvider),
  ),
  name: 'ffmpegServiceProvider',
);

final exportServiceProvider = Provider<ExportService>(
  (_) => ExportService(),
  name: 'exportServiceProvider',
);

final pngFileServiceProvider = Provider<PngFileService>(
  (_) => PngFileService(),
  name: 'pngFileServiceProvider',
);

final pngOptimizerProvider = Provider<PngOptimizer>(
  (_) => PngOptimizer(),
  name: 'pngOptimizerProvider',
);

final imageFileServiceProvider = Provider((_) => ImageFileService());
final upscaleModelsEnabledProvider = Provider((_) => ModelRunner.enabled);

final upscaleEncoderAvailabilityProvider =
    FutureProvider.autoDispose<Map<UpscaleOutputFormat, bool>>((ref) async {
      final ffmpeg = ref.watch(ffmpegServiceProvider);
      final supported = await Future.wait([
        ffmpeg.supportsStillEncoder('png'),
        ffmpeg.supportsStillEncoder('mjpeg'),
        ffmpeg.supportsStillEncoder('libwebp'),
      ]);
      return {
        UpscaleOutputFormat.png: supported[0],
        UpscaleOutputFormat.jpeg: supported[1],
        UpscaleOutputFormat.webp: supported[2],
        UpscaleOutputFormat.original: true,
      };
    });

// Sessions belong to a single run, even when a disposed screen is draining
// an in-flight command while a new screen starts another run.
final upscaleEngineFactoryProvider = Provider<UpscaleEngine Function()>((ref) {
  final ffmpeg = ref.watch(ffmpegServiceProvider);
  return () => StillImageEngine(
    ffmpeg,
    runner: ModelRunner(
      forceCpu: () async {
        try {
          return (await ref.read(
            appSettingsProvider.future,
          )).softwareVideoPreview;
        } on Object {
          return true;
        }
      },
    ),
  );
});

final permissionServiceProvider = Provider<PermissionService>(
  (_) => PermissionService(),
  name: 'permissionServiceProvider',
);

// ── Screen Record ──────────────────────────────────────────────────────────────

final recordSettingsServiceProvider = Provider<RecordSettingsService>(
  (_) => RecordSettingsService(),
  name: 'recordSettingsServiceProvider',
);

final nativeWindowChannelProvider = Provider<NativeWindowChannel>(
  (_) => NativeWindowChannel(),
  name: 'nativeWindowChannelProvider',
);

// ── App settings ───────────────────────────────────────────────────────────────

/// Global user preferences (app-wide, not per-tool options).
enum UiSize { defaultSize, large }

class AppSettings {
  const AppSettings({
    this.softwareVideoPreview = false,
    this.localeCode,
    this.uiSize = UiSize.defaultSize,
  });

  /// Windows: render the video preview through media_kit's software
  /// (pixel-buffer) path instead of the default D3D11/ANGLE hardware path.
  /// Works around intermittent black flashes from the plugin's unsynchronized
  /// shared-texture pipeline on some GPUs. Costs CPU and caps the preview
  /// texture at 1080p. The player is configured once at preview mount, so a
  /// change applies the next time the editor is opened.
  /// Image Upscale also uses CPU inference while this setting is enabled.
  final bool softwareVideoPreview;

  /// ISO language code (e.g. 'en', 'vi'). Null = follow system locale.
  final String? localeCode;
  final UiSize uiSize;
}

final appSettingsProvider =
    AsyncNotifierProvider<AppSettingsNotifier, AppSettings>(
      AppSettingsNotifier.new,
      name: 'appSettingsProvider',
    );

class AppSettingsNotifier extends AsyncNotifier<AppSettings> {
  static const _kSoftwareVideoPreview = 'software_video_preview';
  static const _kLocaleCode = 'locale_code';
  Future<void> _writes = Future.value();
  bool _sizeSaving = false;

  Future<T> _enqueue<T>(Future<T> Function() operation) {
    final result = _writes.then((_) => operation());
    _writes = result.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return result;
  }

  @override
  Future<AppSettings> build() async {
    final prefs = await SharedPreferences.getInstance();
    return AppSettings(
      softwareVideoPreview: prefs.getBool(_kSoftwareVideoPreview) ?? false,
      localeCode: prefs.getString(_kLocaleCode),
      uiSize: prefs.get('ui_size') == 'large'
          ? UiSize.large
          : UiSize.defaultSize,
    );
  }

  Future<void> setSoftwareVideoPreview(bool value) async {
    final current = state.valueOrNull ?? const AppSettings();
    state = AsyncData(
      AppSettings(
        softwareVideoPreview: value,
        localeCode: current.localeCode,
        uiSize: current.uiSize,
      ),
    );
    await _enqueue(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kSoftwareVideoPreview, value);
    });
  }

  Future<void> setLocale(String? code) async {
    final current = state.valueOrNull ?? const AppSettings();
    state = AsyncData(
      AppSettings(
        softwareVideoPreview: current.softwareVideoPreview,
        localeCode: code,
        uiSize: current.uiSize,
      ),
    );
    await _enqueue(() async {
      final prefs = await SharedPreferences.getInstance();
      if (code == null) {
        await prefs.remove(_kLocaleCode);
      } else {
        await prefs.setString(_kLocaleCode, code);
      }
    });
  }

  Future<bool> setUiSize(UiSize value) async {
    final current = state.valueOrNull;
    if (current == null || _sizeSaving) return false;
    if (current.uiSize == value) return true;
    _sizeSaving = true;
    state = AsyncData(
      AppSettings(
        softwareVideoPreview: current.softwareVideoPreview,
        localeCode: current.localeCode,
        uiSize: value,
      ),
    );
    final saved = await _enqueue(() async {
      final prefs = await SharedPreferences.getInstance();
      final previous = prefs.get('ui_size');
      try {
        if (await prefs.setString(
          'ui_size',
          value == UiSize.large ? 'large' : 'default',
        )) {
          return true;
        }
      } catch (error, stack) {
        Log.e('AppSettings', 'Failed to save UI size', error, stack);
      }
      try {
        bool restored;
        if (previous is String) {
          restored = await prefs.setString('ui_size', previous);
        } else {
          restored = await prefs.remove('ui_size');
        }
        if (!restored) Log.e('AppSettings', 'Failed to restore UI size');
      } catch (error, stack) {
        Log.e('AppSettings', 'Failed to restore UI size', error, stack);
      }
      return false;
    }).catchError((Object _) => false);
    _sizeSaving = false;
    if (saved) return true;
    final latest = state.valueOrNull ?? current;
    state = AsyncData(
      AppSettings(
        softwareVideoPreview: latest.softwareVideoPreview,
        localeCode: latest.localeCode,
        uiSize: current.uiSize,
      ),
    );
    return false;
  }
}

// ── Recents ────────────────────────────────────────────────────────────────────

final recentsServiceProvider = Provider<RecentsService>(
  (_) => RecentsService(),
  name: 'recentsServiceProvider',
);

final recentsProvider =
    AsyncNotifierProvider<RecentsNotifier, List<RecentExport>>(
      RecentsNotifier.new,
      name: 'recentsProvider',
    );

class RecentsNotifier extends AsyncNotifier<List<RecentExport>> {
  @override
  Future<List<RecentExport>> build() => ref.read(recentsServiceProvider).load();

  Future<void> add(RecentExport item) async {
    await ref.read(recentsServiceProvider).add(item);
    state = AsyncData(
      [item, ...state.valueOrNull ?? <RecentExport>[]].take(10).toList(),
    );
  }

  Future<void> clear() async {
    await ref.read(recentsServiceProvider).clear();
    state = const AsyncData([]);
  }

  Future<void> remove(RecentExport item) async {
    await ref.read(recentsServiceProvider).remove(item);
    state = AsyncData(
      (state.valueOrNull ?? <RecentExport>[])
          .where(
            (saved) =>
                saved.path != item.path ||
                saved.toolRoute != item.toolRoute ||
                saved.timestamp != item.timestamp,
          )
          .toList(),
    );
  }
}
