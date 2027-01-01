import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';
import '../core/services/files/temp_file_service.dart';
import '../core/services/providers.dart';
import '../core/utils/logger.dart';
import 'app.dart';

Future<void> bootstrap() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Log.init();
  MediaKit.ensureInitialized();

  if (Platform.isWindows || Platform.isLinux) {
    await windowManager.ensureInitialized();
    const options = WindowOptions(
      size: Size(1280, 720),
      minimumSize: Size(800, 560),
      center: true,
      backgroundColor: Colors.transparent,
      skipTaskbar: false,
      titleBarStyle: TitleBarStyle.hidden,
      title: 'Gifolomora',
    );
    windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }

  await TempFileService().sweepStale();

  final container = ProviderContainer();
  try {
    await container.read(appSettingsProvider.future);
  } catch (error, stack) {
    Log.e('Bootstrap', 'Failed to load app settings', error, stack);
  }

  runApp(
    UncontrolledProviderScope(container: container, child: GifolomoraApp()),
  );
}
