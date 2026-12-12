import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:warpscout_x/core.dart' as core;
import 'package:warpscout_x/l10n/generated/app_localizations_ru.dart';
import 'package:warpscout_x/localization.dart';
import 'package:warpscout_x/notice.dart';
import 'package:warpscout_x/scout.dart';
import 'package:warpscout_x/settings_store.dart';

Uint8List bytes(String value) => utf8.encode(value);

void main() {
  test('Localizes a parameterized validation error returned by Go', () {
    final problem = core.validateSettings(const AwgSettings(jmax: 1281).wire)!;
    expect(problem.code, NoticeCode.junkSizeRange);
    expect(problem.value, 1280);
    expect(
      problem.localized(AppLocalizationsRu()),
      'Укажите для Jmin и Jmax от 1 до 1280 байт. Jmin должен быть не больше Jmax.',
    );
  });

  late Directory folder;
  late SettingsStore store;
  late File account;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('warpscout-settings-test-');
    store = SettingsStore(directory: () async => folder);
    account = File('${folder.path}/warp-account.json');
    await account.writeAsString('synthetic account fixture');
  });

  tearDown(() => folder.delete(recursive: true));

  test(
    'Persists the latest settings and resets without changing account data',
    () async {
      final scout = _Scout(store);
      await scout.initialize();
      await Future.wait([
        scout.changeSettings(() => scout.count = 18),
        scout.changeSettings(() {
          scout.count = 22;
          scout.port = 500;
          scout.measureSpeed = true;
          scout.awg = const AwgSettings(mode: 'custom', packet: '<b 0x0102>');
          scout.filters['hideDme'] = false;
          scout.filters['sort'] = 'speed';
        }),
      ]);
      scout.dispose();

      final restored = _Scout(store);
      addTearDown(restored.dispose);
      await restored.initialize();
      expect(restored.count, 22);
      expect(restored.port, 500);
      expect(restored.measureSpeed, isTrue);
      expect(restored.awg.packet, '<b 0x0102>');
      expect(restored.filters['hideDme'], false);
      expect(restored.filters['sort'], 'speed');
      expect(await restored.replaceSettings(), isTrue);
      expect(restored.hasAccount, isTrue);
      expect(restored.filters['hideDme'], true);
      expect(restored.count, 12);
      expect(await account.readAsString(), 'synthetic account fixture');
    },
  );

  test('Legacy settings keep only DME visibility and ordering', () async {
    final scout = _Scout(store);
    addTearDown(scout.dispose);
    await scout.initialize();
    for (final (excluded, hidden) in <(Object?, bool)>[
      ('', false),
      ('AMS', false),
      (' dMe, ARN ', true),
      ('AMS dme', true),
      (null, true),
      (123, true),
      ('bad!', true),
    ]) {
      final legacy = jsonDecode(encodeSettings(defaultSettings)) as Map;
      legacy['settings']['filters'] = {
        'includeExit': 'DE',
        'excludeExit': 'RU',
        'includeNodes': 'ARN',
        if (excluded != null) 'excludeNodes': excluded,
        'sort': 'endpoint',
      };
      final raw = jsonEncode(legacy);
      await store.write(raw);
      final loaded = _Scout(store);
      await loaded.initialize();
      expect(loaded.removedFilters, isTrue);
      expect(loaded.filters, {'hideDme': hidden, 'sort': 'endpoint'});
      loaded.dispose();
      expect(await scout.replaceSettings(bytes(raw)), isTrue);
      expect(scout.removedFilters, isTrue);
      expect(scout.filters, {'hideDme': hidden, 'sort': 'endpoint'});
      final restored = decodeSettings((await store.read())!);
      expect(restored.removedFilters, isFalse);
      expect(restored.values['filters'], scout.filters);
    }
    await scout.replaceSettings();
    expect(scout.removedFilters, isFalse);
    expect(scout.filters, defaultFilters);
  });

  test('Recovers valid fields locally but rejects an invalid import', () async {
    final data = encodeSettings({
      ...defaultSettings,
      'count': 19,
      'workers': -1,
    });
    await store.write(data);
    final scout = _Scout(store);
    addTearDown(scout.dispose);
    await scout.initialize();
    expect(scout.count, 19);
    expect(scout.workers, 2);
    expect(scout.settingsMessage?.code, NoticeCode.settingsPartiallyRecovered);
    await expectLater(
      scout.replaceSettings(bytes(data)),
      throwsFormatException,
    );
    expect(scout.count, 19);
  });

  test('Protects a newer settings file until explicit replacement', () async {
    final futureData = encodeSettings(defaultSettings)
        .replaceFirst('"version":1', '"version":2');
    await store.write(futureData);
    final scout = _Scout(store);
    addTearDown(scout.dispose);
    await scout.initialize();
    expect(scout.settingsMessage?.code, NoticeCode.settingsVersionUnsupported);
    await scout.changeSettings(() => scout.count = 15);
    expect(utf8.decode((await store.read())!), futureData);
    expect(await scout.replaceSettings(), isTrue);
    expect(utf8.decode((await store.read())!), encodeSettings(defaultSettings));
  });

  test(
    'Accepts pre-localization settings while keeping the active language',
    () async {
      final oldSettings = {...defaultSettings}..remove('language');
      final data = encodeSettings(oldSettings);
      await store.write(data);
      final scout = _Scout(store);
      addTearDown(scout.dispose);
      await scout.initialize();
      expect(scout.settingsMessage, isNull);
      expect(scout.language, AppLanguage.system);
      await scout.changeSettings(() => scout.language = AppLanguage.ru);
      expect(await scout.replaceSettings(bytes(data)), isTrue);
      expect(scout.language, AppLanguage.ru);
      expect(await scout.replaceSettings(), isTrue);
      expect(scout.language, AppLanguage.ru);
    },
  );

  test(
    'Imports only known settings fields and never exports account secrets',
    () async {
      final data = encodeSettings({
        ...defaultSettings,
        'private_key': 'synthetic-key',
        'token': 'synthetic-token',
      });
      final scout = _Scout(store);
      addTearDown(scout.dispose);
      await scout.initialize();
      expect(await scout.replaceSettings(bytes(data)), isTrue);
      expect(scout.settingsData(), encodeSettings(defaultSettings));
      expect(
        utf8.decode((await store.read())!),
        encodeSettings(defaultSettings),
      );
      expect(await account.readAsString(), 'synthetic account fixture');
    },
  );
}

class _Scout extends Scout {
  _Scout(SettingsStore store) : super(settingsStore: store);

  @override
  Future<void> restore() async => change(() => hasAccount = ready = true);
}
