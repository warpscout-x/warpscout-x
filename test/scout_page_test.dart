import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:warpscout_x/account_store.dart';
import 'package:warpscout_x/main.dart';
import 'package:warpscout_x/notice.dart';
import 'package:warpscout_x/scout.dart';
import 'package:warpscout_x/settings_store.dart';

void main() {
  testWidgets('Closing manual input in Russian leaves results unchanged', (
    tester,
  ) async {
    final dispatcher = tester.platformDispatcher;
    dispatcher.localesTestValue = [const Locale('ru')];
    dispatcher.platformBrightnessTestValue = Brightness.dark;
    dispatcher.textScaleFactorTestValue = 1.35;
    addTearDown(dispatcher.clearLocalesTestValue);
    addTearDown(dispatcher.clearPlatformBrightnessTestValue);
    addTearDown(dispatcher.clearTextScaleFactorTestValue);
    await tester.binding.setSurfaceSize(const Size(320, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final scout = _FixtureScout();
    await tester.pumpWidget(WarpScout(createScout: () => scout));
    await tester.pumpAndSettle();
    scout.startScan();
    scout.cancel();
    await tester.pumpAndSettle();
    final before = scout.scan;
    final manual = find.text('Проверить адреса вручную');
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    await tester.ensureVisible(manual);
    await tester.pumpAndSettle();
    await tester.tap(manual);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextButton),
      ),
    );
    await tester.pumpAndSettle();
    expect(scout.scan, same(before));
    expect(scout.request, isNull);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'Manual input keeps invalid lines editable and starts only on confirmation',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 820));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final scout = _FixtureScout();
      await tester.pumpWidget(WarpScout(createScout: () => scout));
      await tester.pumpAndSettle();
      final manual = find.text('Check specific addresses');
      await tester.ensureVisible(manual);
      await tester.tap(manual);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '192.0.2.1:500\nbad');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Check'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Line 2 requires'), findsOneWidget);
      expect(scout.request, isNull);
      await tester.enterText(find.byType(TextField), '192.0.2.1:500');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Check'));
      await tester.pumpAndSettle();
      expect(scout.request?.$1, TargetMode.manual);
      expect(scout.request?.$2, ['192.0.2.1:500']);
      expect(find.text('Scan results'), findsOneWidget);
    },
  );

  testWidgets(
    'Single and selected rechecks use explicit modes and show a hidden node change',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final scout = _FixtureScout()..includeUnknownIssue = true;
      await tester.pumpWidget(WarpScout(createScout: () => scout));
      await tester.pumpAndSettle();
      scout.startScan();
      scout.cancel();
      await tester.tap(find.text('Results'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('192.0.2.24:2408'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Recheck'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Check'));
      await tester.pumpAndSettle();
      expect(scout.request?.$1, TargetMode.previous);
      expect(scout.request?.$2, ['192.0.2.24:2408']);
      await tester.tap(find.text('Recheck selected endpoints'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use each endpoint’s last settings'));
      for (final tile in find.byType(CheckboxListTile).evaluate().toList()) {
        await tester.tap(find.byWidget(tile.widget));
      }
      await tester.pumpAndSettle();
      await tester.tap(find.text('Check'));
      await tester.pumpAndSettle();
      expect(scout.request?.$1, TargetMode.current);
      expect(scout.request?.$2, ['192.0.2.24:2408', '192.0.2.29:2408']);
      scout.change(
        () => scout.scan = ScanResult({
          ...scout.scan!.data,
          'repeat_total': 2,
          'changes': [
            <String, dynamic>{
              'endpoint': '192.0.2.24:2408',
              'status': 'ok',
              'old_node': 'ARN',
              'node': 'DME',
              'old_exit': 'RU',
              'exit': 'RU',
            },
          ],
          'rows': <Map<String, dynamic>>[],
        }),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('ARN → DME · DME hidden'), findsOneWidget);
      expect(find.textContaining('RU → RU'), findsNothing);
      expect(
        find.byTooltip('Export profile for 192.0.2.24:2408'),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Expansion follows the same endpoint after a speed update and reorder',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1240, 1050));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final scout = _FixtureScout();
      await tester.pumpWidget(WarpScout(createScout: () => scout));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Results'));
      final first = <String, dynamic>{
        'endpoint': '192.0.2.1:500',
        'status': 'ok',
        'checked_at_ms': 1700000000000,
        'elapsed_ms': 321,
        'rtt_ms': 0,
        'loss_pct': 0,
        'config': 'fixture',
      };
      final other = <String, dynamic>{
        'endpoint': '192.0.2.2:500',
        'status': 'ok',
        'elapsed_ms': 765,
        'config': 'fixture',
      };
      void update(List<Map<String, dynamic>> rows) => scout.change(
        () => scout.scan = ScanResult({
          'total': 4,
          'complete': 4,
          'attempts': 6,
          'working': 3,
          'failed': 1,
          'torn': 0,
          'speed_total': 0,
          'done': true,
          'rows': rows,
        }),
      );
      update([first, other]);
      await tester.pumpAndSettle();
      expect(find.text('Working endpoints · 2 of 3 shown'), findsOneWidget);
      expect(find.text('Hidden (DME) · 2'), findsOneWidget);
      expect(find.text('0.0 ms'), findsOneWidget);
      expect(find.text('—'), findsNWidgets(2));
      expect(find.text('Probe duration · 321 ms'), findsNothing);
      Focus.of(tester.element(find.text('192.0.2.1:500'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.textContaining(RegExp('Checked .*23')), findsOneWidget);
      update([
        other,
        {...first, 'speed_mbps': 12.5},
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Probe duration · 321 ms'), findsOneWidget);
      expect(find.text('Probe duration · 765 ms'), findsNothing);
      expect(find.text('12.5 Mbps'), findsOneWidget);
      expect(
        find.byTooltip('Export profile for 192.0.2.1:500'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Hidden successes and failed scans on narrow screens with large text',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final scout = _FixtureScout();
      await tester.pumpWidget(WarpScout(createScout: () => scout));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Results'));
      for (final hidden in [true, false]) {
        scout.change(
          () => scout.scan = ScanResult({
            'total': 2,
            'complete': 2,
            'attempts': 2,
            'working': hidden ? 1 : 0,
            'failed': hidden ? 1 : 2,
            'torn': 0,
            'speed_total': 0,
            'done': true,
            'rows': [
              {
                'endpoint': '192.0.2.45:500',
                'status': 'failed',
                'issue': {'code': 'futureCode'},
              },
            ],
          }),
        );
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView), const Offset(0, -1200));
        await tester.pumpAndSettle();
        expect(
          find.textContaining(
            hidden ? 'All working endpoints use DME' : 'No endpoints passed',
          ),
          findsOneWidget,
        );
        expect(find.text('192.0.2.45:500'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );

  for (final ru in [false, true]) {
    testWidgets('DME policy and speed outcomes (ru=$ru)', (tester) async {
      final dispatcher = tester.platformDispatcher;
      dispatcher.localesTestValue = [Locale(ru ? 'ru' : 'en')];
      dispatcher.platformBrightnessTestValue = ru
          ? Brightness.dark
          : Brightness.light;
      addTearDown(dispatcher.clearLocalesTestValue);
      addTearDown(dispatcher.clearPlatformBrightnessTestValue);
      await tester.binding.setSurfaceSize(
        ru ? const Size(320, 720) : const Size(1150, 800),
      );
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final scout = _FixtureScout();
      await tester.pumpWidget(WarpScout(createScout: () => scout));
      await tester.pumpAndSettle();
      await tester.tap(find.text(ru ? 'Результаты' : 'Results'));
      await tester.pumpAndSettle();
      final toggle = find.text(
        ru ? 'Скрывать DME (Москва)' : 'Hide DME (Moscow)',
      );
      expect(toggle, findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(scout.filters['hideDme'], false);
      expect(
        find.textContaining(ru ? 'скрыт по умолчанию' : 'hidden by default'),
        findsOneWidget,
      );

      for (final (attempted, skipped) in [
        (false, false),
        (false, true),
        (true, true),
        (true, false),
      ]) {
        scout.change(() {
          scout.scan = ScanResult({
            'total': 1,
            'attempts': 1,
            'complete': 1,
            'working': 1,
            'failed': 0,
            'torn': 0,
            'done': true,
            'speed_enabled': attempted || skipped,
            'speed_total': attempted ? 1 : 0,
            'speed_complete': attempted ? 1 : 0,
            'rows': [
              {
                'endpoint': '192.0.2.24:2408',
                'status': 'ok',
                'colo': attempted ? 'ARN' : 'DME',
                'exit': 'RU',
                'speed_attempted': attempted,
                if (skipped) 'speed_skip': 'dme',
              },
            ],
          });
        });
        await tester.pumpAndSettle();
        if (ru) {
          await tester.drag(find.byType(ListView), const Offset(0, -550));
          await tester.pumpAndSettle();
        }
        expect(
          find.textContaining(
            ru ? 'Замер скорости пропущен' : 'Speed test skipped',
          ),
          skipped ? findsOneWidget : findsNothing,
        );
        expect(
          find.textContaining(ru ? 'смены узла' : 'node changed'),
          attempted && skipped ? findsOneWidget : findsNothing,
        );
        expect(
          find.text(ru ? 'Загрузка' : 'Download'),
          attempted && !skipped ? findsOneWidget : findsNothing,
        );
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets(
    'Partial results and cancellation survive navigation and resize',
    (tester) async {
      final scout = _FixtureScout();
      await tester.binding.setSurfaceSize(const Size(390, 750));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(WarpScout(createScout: () => scout));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start scan'));
      await tester.pumpAndSettle();
      expect(find.text('Endpoints checked: 1 of 12'), findsOneWidget);
      expect(find.text('IP:port attempts: 3'), findsOneWidget);
      final partial = find.text('View partial results');
      await tester.ensureVisible(partial);
      await tester.tap(partial);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -480));
      await tester.pumpAndSettle();
      expect(find.text('192.0.2.24:2408'), findsOneWidget);
      expect(
        find.byTooltip('Export profile for 192.0.2.24:2408'),
        findsOneWidget,
      );

      await tester.drag(find.byType(ListView), const Offset(0, 600));
      await tester.pumpAndSettle();
      await tester.binding.setSurfaceSize(const Size(1100, 620));
      await tester.pumpAndSettle();
      expect(find.text('Scan results'), findsOneWidget);
      expect(find.text('192.0.2.24:2408'), findsOneWidget);
      expect(scout.starts, 1);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(scout.busy, isFalse);
      expect(find.text('1 of 12 checked · Canceled'), findsOneWidget);
      expect(
        find.text('IP:port attempts: 3 · Unfinished IPs: 11'),
        findsOneWidget,
      );
      expect(find.text('192.0.2.24:2408'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final (label, size) in [
    ('phone', const Size(360, 800)),
    ('desktop', const Size(1200, 780)),
  ]) {
    testWidgets('Opens settings and About on $label', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const WarpScout(
          accountStore: _EmptyStore(),
          settingsStore: _MemorySettings(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Start scan'), findsOneWidget);
      expect(
        find.byType(size.width < 880 ? NavigationBar : NavigationRail),
        findsOneWidget,
      );
      await tester.tap(find.text('WARP account'));
      await tester.pumpAndSettle();
      expect(find.text('Create account'), findsOneWidget);
      expect(find.text('Import account'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Scan settings'));
      await tester.pumpAndSettle();
      expect(find.text('Auto'), findsOneWidget);
      final settings = find.text('AmneziaWG settings');
      await tester.ensureVisible(settings);
      await tester.tap(settings);
      await tester.pumpAndSettle();
      await tester.tap(find.text('No I1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(find.text('No I1'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('About WarpScout-X'));
      await tester.pumpAndSettle();
      const version = String.fromEnvironment('WARP_APP_VERSION');
      const build = String.fromEnvironment('WARP_APP_BUILD');
      expect(
        find.text(
          version.isEmpty ? 'Development build' : '$version (build $build)',
        ),
        findsOneWidget,
      );
      expect(find.text('WarpScout-X website'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextButton),
        ),
        findsNWidgets(2),
      );
    });
  }

  testWidgets('A storage failure leaves account actions available', (
    tester,
  ) async {
    await tester.pumpWidget(
      const WarpScout(
        accountStore: _UnavailableStore(),
        settingsStore: _MemorySettings(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('WARP account'));
    await tester.pumpAndSettle();
    expect(find.text('Retry loading account'), findsOneWidget);
    expect(
      find.widgetWithText(OutlinedButton, 'Create account'),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(OutlinedButton, 'Import account'),
      findsOneWidget,
    );
  });

  testWidgets('Preserves navigation and filter edits when resized', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dispatcher = tester.platformDispatcher;
    dispatcher.platformBrightnessTestValue = Brightness.dark;
    dispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(dispatcher.clearPlatformBrightnessTestValue);
    addTearDown(dispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      const WarpScout(
        accountStore: _EmptyStore(),
        settingsStore: _MemorySettings(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Results'));
    await tester.pumpAndSettle();
    expect(find.text('Scan results'), findsOneWidget);
    final toggle = find.text('Hide DME (Moscow)');
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    await tester.binding.setSurfaceSize(const Size(1200, 620));
    dispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.text('Scan results'), findsOneWidget);
    await tester.tap(find.text('Scanner'));
    await tester.pumpAndSettle();
    expect(find.text('Start scan'), findsOneWidget);
    await tester.tap(find.text('Results'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Restores the selected language and follows the system on request',
    (tester) async {
      final dispatcher = tester.platformDispatcher;
      dispatcher.localesTestValue = const [Locale('fr', 'FR')];
      addTearDown(dispatcher.clearLocalesTestValue);
      final settings = _WritableSettings();
      WarpScout app() =>
          WarpScout(accountStore: const _EmptyStore(), settingsStore: settings);

      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.text('Start scan'), findsOneWidget);
      await _chooseLanguage(tester, 'Language', 'Русский');
      expect(find.text('Начать сканирование'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.text('Начать сканирование'), findsOneWidget);
      await _chooseLanguage(tester, 'Язык', 'Язык системы');
      expect(find.text('Start scan'), findsOneWidget);
      dispatcher.localesTestValue = const [Locale('ru', 'RU')];
      await tester.pumpAndSettle();
      expect(find.text('Начать сканирование'), findsOneWidget);
    },
  );

  testWidgets(
    'Changes language during a scan with localized metrics and errors',
    (tester) async {
      final scout = _FixtureScout()..includeUnknownIssue = true;
      await tester.binding.setSurfaceSize(const Size(390, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(WarpScout(createScout: () => scout));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start scan'));
      await tester.pumpAndSettle();
      final partial = find.text('View partial results');
      await tester.ensureVisible(partial);
      await tester.tap(partial);
      await tester.pumpAndSettle();

      await _chooseLanguage(tester, 'Language', 'Русский');
      expect(find.text('Результаты сканирования'), findsOneWidget);
      expect(find.text('Попыток подключения к IP:порт: 3'), findsOneWidget);
      expect(find.text('18,8 мс'), findsOneWidget);
      expect(find.text('192.0.2.24:2408'), findsOneWidget);
      expect(scout.starts, 1);
      expect(scout.busy, isTrue);
      await tester.tap(find.text('Отменить'));
      await tester.pumpAndSettle();
      expect(find.text('Проверено 2 из 12 · Отменено'), findsOneWidget);
      final group = find.text('Ошибки и разрывы туннеля (1)');
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
      await tester.tap(group);
      await tester.pumpAndSettle();
      final problem = find.text('Произошла ошибка. Попробуйте ещё раз.');
      await tester.scrollUntilVisible(
        problem,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(problem, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final (label, size, brightness) in [
    ('phone', const Size(320, 780), Brightness.light),
    ('desktop', const Size(1100, 780), Brightness.dark),
  ]) {
    testWidgets('Preserves unsaved AWG input with enlarged text on $label', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final dispatcher = tester.platformDispatcher;
      dispatcher.platformBrightnessTestValue = brightness;
      dispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(dispatcher.clearPlatformBrightnessTestValue);
      addTearDown(dispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        const WarpScout(
          accountStore: _EmptyStore(),
          settingsStore: _MemorySettings(),
        ),
      );
      await tester.pumpAndSettle();
      final scanSettings = find.text('Scan settings');
      await tester.scrollUntilVisible(
        scanSettings,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(scanSettings);
      await tester.pumpAndSettle();
      final awg = find.text('AmneziaWG settings');
      await tester.ensureVisible(awg);
      await tester.tap(awg);
      await tester.pumpAndSettle();
      final count = find.widgetWithText(TextField, 'Packet count (Jc)');
      await tester.ensureVisible(count);
      await tester.enterText(count, '7');

      await _chooseLanguage(tester, 'Language', 'Русский');
      expect(find.text('7'), findsOneWidget);
      expect(find.text('Число пакетов (Jc)'), findsOneWidget);
      await tester.tap(find.text('Применить'));
      await tester.pumpAndSettle();
      expect(find.text('Настройки сканирования'), findsWidgets);
      expect(find.text('Свой'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

Future<void> _chooseLanguage(
  WidgetTester tester,
  String tooltip,
  String choice,
) async {
  await tester.tap(find.byTooltip(tooltip));
  await tester.pumpAndSettle();
  await tester.tap(
    find.widgetWithText(CheckedPopupMenuItem<AppLanguage>, choice),
  );
  await tester.pumpAndSettle();
}

class _EmptyStore extends AccountStore {
  const _EmptyStore();

  @override
  Future<Never?> read() async => null;
}

class _UnavailableStore extends AccountStore {
  const _UnavailableStore();

  @override
  Future<Never?> read() async => throw StateError('Storage unavailable');
}

class _MemorySettings extends SettingsStore {
  const _MemorySettings();

  @override
  Future<Uint8List?> read() async => null;

  @override
  Future<void> write(String data) async {}
}

class _WritableSettings extends SettingsStore {
  Uint8List? bytes;

  @override
  Future<Uint8List?> read() async => bytes;

  @override
  Future<void> write(String data) async => bytes = utf8.encode(data);
}

class _FixtureScout extends Scout {
  _FixtureScout() : super(settingsStore: const _MemorySettings());

  (TargetMode, List<String>)? request;
  @override
  bool checkTargets(TargetMode mode, List<String> lines) {
    if (lines.contains('bad')) {
      report(const Notice(NoticeCode.invalidTargetLine, 2));
      return false;
    }
    request = (mode, lines);
    return true;
  }

  int starts = 0;

  @override
  Future<void> restore() async => change(() {
    ready = true;
    hasAccount = true;
    saved = true;
  });

  @override
  void startScan() => change(() {
    starts++;
    busy = true;
    scan = ScanResult({
      'total': 12,
      'attempts': 3,
      'complete': includeUnknownIssue ? 2 : 1,
      'working': 1,
      'failed': includeUnknownIssue ? 1 : 0,
      'torn': 0,
      'port_checks_complete': 4,
      'port_checks_total': 4,
      'speed_total': 0,
      'rows': [
        {
          'status': 'ok',
          'endpoint': '192.0.2.24:2408',
          'colo': 'ARN',
          'colo_country': 'SE',
          'exit': 'DE',
          'rtt_ms': 18.8,
          'loss_pct': 0,
          'config': 'synthetic profile',
        },
        if (includeUnknownIssue)
          {
            'status': 'failed',
            'endpoint': '192.0.2.29:2408',
            'issue': {
              'code': 'futureCode',
              'message': 'Untranslated diagnostic',
            },
          },
      ],
    });
  });

  bool includeUnknownIssue = false;

  @override
  void cancel() {
    final result = scan;
    if (!busy || result == null) return;
    change(() {
      busy = false;
      scan = ScanResult({...result.data, 'done': true, 'canceled': true});
    });
  }
}
