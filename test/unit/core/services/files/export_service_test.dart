import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/files/export_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/export');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('Android passes source path and returns document metadata', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'exportMedia');
      expect(call.arguments, {'path': '/cache/video.mp4', 'name': 'studio.mp4'});
      return {'uri': 'content://provider/document/1', 'name': 'studio (1).mp4'};
    });
    final result = await ExportService(android: true, androidChannel: channel)
        .saveVideo(File('/cache/video.mp4'), defaultName: 'studio.mp4');
    expect(result!.isDocument, isTrue);
    expect(result.path, 'content://provider/document/1');
    expect(result.displayName, 'studio (1).mp4');
  });

  test('cancellation and errors remain distinct and release guard', () async {
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls++;
      if (calls == 1) throw PlatformException(code: 'access');
      return null;
    });
    final service = ExportService(android: true, androidChannel: channel);
    await expectLater(service.saveGif(File('/cache/a.gif')), throwsA(isA<PlatformException>()));
    expect(await service.saveGif(File('/cache/a.gif')), isNull);
  });

  test('rejects overlapping saves until picker completes', () async {
    final picker = Completer<Object?>();
    messenger.setMockMethodCallHandler(channel, (_) => picker.future);
    final service = ExportService(android: true, androidChannel: channel);
    final first = service.saveGif(File('/cache/a.gif'));
    await expectLater(service.saveGif(File('/cache/b.gif')), throwsStateError);
    picker.complete(null);
    expect(await first, isNull);
  });
}
