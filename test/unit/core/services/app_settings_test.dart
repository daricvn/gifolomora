import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

void main() {
  test('failed settings load can be retried', () async {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesStorePlatform.instance = _FailingReadStore();
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await expectLater(
      container.read(appSettingsProvider.future),
      throwsStateError,
    );
    container.invalidate(appSettingsProvider);
    expect(
      (await container.read(appSettingsProvider.future)).uiSize,
      UiSize.defaultSize,
    );
  });
  test('failed size write rolls back and permits retry', () async {
    SharedPreferences.setMockInitialValues({});
    final store = _FailingStore();
    SharedPreferencesStorePlatform.instance = store;
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(appSettingsProvider.future);
    final notifier = container.read(appSettingsProvider.notifier);
    final failed = notifier.setUiSize(UiSize.large);
    final locale = notifier.setLocale('fr');
    expect(await failed, isFalse);
    await locale;
    expect(
      container.read(appSettingsProvider).valueOrNull!.uiSize,
      UiSize.defaultSize,
    );
    expect(container.read(appSettingsProvider).valueOrNull!.localeCode, 'fr');
    expect(await notifier.setUiSize(UiSize.large), isTrue);
    final restored = ProviderContainer();
    addTearDown(restored.dispose);
    final settings = await restored.read(appSettingsProvider.future);
    expect(settings.uiSize, UiSize.large);
    expect(settings.localeCode, 'fr');
  });
  test('UI size persists and other settings survive updates', () async {
    SharedPreferences.setMockInitialValues({
      'locale_code': 'de',
      'software_video_preview': true,
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(
      (await container.read(appSettingsProvider.future)).uiSize,
      UiSize.defaultSize,
    );
    expect(
      await container
          .read(appSettingsProvider.notifier)
          .setUiSize(UiSize.large),
      isTrue,
    );
    await container.read(appSettingsProvider.notifier).setLocale('fr');
    await container
        .read(appSettingsProvider.notifier)
        .setSoftwareVideoPreview(false);
    final restored = ProviderContainer();
    addTearDown(restored.dispose);
    final settings = await restored.read(appSettingsProvider.future);
    expect(settings.uiSize, UiSize.large);
    expect(settings.localeCode, 'fr');
    expect(settings.softwareVideoPreview, isFalse);
  });

  test('unknown UI size falls back to default', () async {
    SharedPreferences.setMockInitialValues({'ui_size': 42});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(
      (await container.read(appSettingsProvider.future)).uiSize,
      UiSize.defaultSize,
    );
  });
}

class _FailingStore extends InMemorySharedPreferencesStore {
  _FailingStore() : super.empty();
  bool failNext = true;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == 'flutter.ui_size' && failNext) {
      failNext = false;
      return false;
    }
    return super.setValue(valueType, key, value);
  }
}

class _FailingReadStore extends InMemorySharedPreferencesStore {
  _FailingReadStore() : super.empty();
  bool failNext = true;

  @override
  Future<Map<String, Object>> getAll() async {
    if (failNext) {
      failNext = false;
      throw StateError('read failed');
    }
    return super.getAll();
  }
}
