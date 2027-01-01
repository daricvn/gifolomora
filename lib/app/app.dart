import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';
import '../core/services/ffmpeg/gm_worker.dart';
import '../core/services/files/temp_file_service.dart';
import '../core/services/providers.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/glass/glass_confirm_dialog.dart';
import '../features/screen_record/controller/record_controller.dart';
import '../l10n/app_localizations.dart';
import '../router/app_router.dart';

class GifolomoraApp extends ConsumerStatefulWidget {
  const GifolomoraApp({super.key});

  @override
  ConsumerState<GifolomoraApp> createState() => _GifolomoraAppState();
}

typedef _TerminateProcessNative =
    Int32 Function(IntPtr hProcess, Uint32 uExitCode);
typedef _TerminateProcessDart = int Function(int hProcess, int uExitCode);

// Called after recorder, worker and temp cleanup. TerminateProcess allows
// the window-teardown watchdog to exit without waiting for DLL detach.
void _hardExit() {
  if (!Platform.isWindows) {
    exit(0);
  }
  final kernel32 = DynamicLibrary.open('kernel32.dll');
  final terminateProcess = kernel32
      .lookupFunction<_TerminateProcessNative, _TerminateProcessDart>(
        'TerminateProcess',
      );
  terminateProcess(-1, 0);
}

class _GifolomoraAppState extends ConsumerState<GifolomoraApp>
    with WindowListener {
  // Set the instant onWindowClose starts — guards against a second
  // WM_CLOSE (e.g. X mashed again) re-entering mid-dialog/mid-cleanup and
  // stacking a second confirm dialog or a second destroy() call.
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          final interrupted = await const MethodChannel(
            'gifolomora/png_documents',
          ).invokeMethod<bool>('takeInterruptedExport');
          final context = rootNavigatorKey.currentContext;
          if (interrupted == true && context != null && context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  AppLocalizations.of(context)!.studioExportInterrupted,
                ),
              ),
            );
          }
        } on PlatformException {
          // Failure to read the marker must not prevent app startup.
        }
      });
    }
    if (Platform.isWindows || Platform.isLinux) {
      windowManager.addListener(this);
      windowManager.setPreventClose(true);
    }
  }

  @override
  void dispose() {
    if (Platform.isWindows || Platform.isLinux) {
      windowManager.removeListener(this);
    }
    super.dispose();
  }

  static const _noConfirmExitRoutes = {'/', '/about', '/screen-record'};

  // Users have hit an intermittent "app freezes for a while before exiting"
  // bug that doesn't reproduce on demand. This appends a timestamped line
  // per exit stage to %TEMP%\gifolomora_exit.log — whichever stage is last
  // on disk after a hang names where it stuck. Uses Directory.systemTemp
  // (not TempFileService's base dir) because wipeAll() below deletes that
  // whole directory, which would erase the log before it could be read.
  static File get _exitLogFile =>
      File(p.join(Directory.systemTemp.path, 'gifolomora_exit.log'));

  Future<void> _logExitStep(String step) async {
    try {
      await _exitLogFile.writeAsString(
        '${DateTime.now().toIso8601String()} $step\n',
        mode: FileMode.append,
      );
    } catch (_) {}
  }

  void _logExitStepSync(String step) {
    try {
      _exitLogFile.writeAsStringSync(
        '${DateTime.now().toIso8601String()} $step\n',
        mode: FileMode.append,
      );
    } catch (_) {}
  }

  // Intercepted via setPreventClose so active workers can stop before we
  // wipe temporary files and destroy the window.
  @override
  void onWindowClose() async {
    if (_closing) return;
    _closing = true;

    // .uri.path is stale for pushed routes (go_router only updates it on
    // go()/replace(), not push()) — matches.last.matchedLocation reflects
    // the actual top route regardless of how it was navigated to.
    final location = appRouter
        .routerDelegate
        .currentConfiguration
        .matches
        .last
        .matchedLocation;
    await _logExitStep('onWindowClose start, route=$location');

    if (!_noConfirmExitRoutes.contains(location)) {
      final context = rootNavigatorKey.currentContext;
      if (context == null || !context.mounted) {
        _closing = false;
        return;
      }
      final l10n = AppLocalizations.of(context)!;
      final confirmed = await GlassConfirmDialog.show(
        context,
        title: l10n.exitDialogTitle,
        message: l10n.exitDialogMessage,
        confirmLabel: l10n.exitConfirmLabel,
      );
      if (confirmed != true) {
        _closing = false;
        await _logExitStep('exit cancelled by user');
        return;
      }
    }

    // Hide the window before cleanup/teardown so any hang in the steps below
    // (native cleanup, temp wipe, engine shutdown) is invisible to the user
    // instead of reading as a frozen "Not Responding" window.
    await windowManager.hide();
    await _logExitStep('window hidden, starting cleanup');

    final s = ref.read(recordControllerProvider).valueOrNull;
    try {
      await ref.read(recordControllerProvider.notifier).cleanupForAppExit();
      await _logExitStep('recorder cleanup done');
    } catch (e) {
      await _logExitStep('recorder cleanup failed: $e');
    }
    final workersStopped = !Platform.isWindows || await GmWorker.shutdown();
    if (!workersStopped) {
      await _logExitStep('FFmpeg worker exit pending, leaving temporary files');
    } else if (s?.settings.deleteTempOnExit ?? true) {
      await TempFileService().wipeAll();
    }
    await _logExitStep('destroying window');

    // Watchdog: if windowManager.destroy() (native engine/window teardown)
    // hangs, force the process down rather than leave it stuck forever.
    // Cleanup already ran above, so this is safe even mid-teardown.
    final watchdog = Timer(const Duration(seconds: 2), () {
      _logExitStepSync('watchdog fired, forcing exit');
      _hardExit();
    });
    await windowManager.destroy();
    watchdog.cancel();
    _hardExit();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appSettingsProvider).valueOrNull;
    final localeCode = settings?.localeCode;
    return MaterialApp.router(
      title: 'Gifolomora',
      theme: AppTheme.dark,
      debugShowCheckedModeBanner: false,
      routerConfig: appRouter,
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            textScaler: settings?.uiSize == UiSize.large
                ? _LargeTextScaler(media.textScaler)
                : media.textScaler,
          ),
          child: child!,
        );
      },
      locale: localeCode == null ? null : Locale(localeCode),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
    );
  }
}

class _LargeTextScaler extends TextScaler {
  const _LargeTextScaler(this.system);
  final TextScaler system;

  @override
  double scale(double fontSize) => system.scale(fontSize) * 1.5;

  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is _LargeTextScaler && other.system == system;

  @override
  int get hashCode => system.hashCode;
}
