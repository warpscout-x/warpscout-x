import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:warpscout_x/account_store.dart';
import 'package:warpscout_x/main.dart';
import 'package:warpscout_x/scout.dart';
import 'package:warpscout_x/scout_theme.dart';
import 'package:warpscout_x/settings_store.dart';

void main() {
  testWidgets(
    'Partial results and cancellation survive navigation and resize',
    (tester) async {
      final scout = _FixtureScout();
      await tester.binding.setSurfaceSize(const Size(390, 750));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: ScoutTheme.build(Brightness.dark),
          home: ScoutPage(
            accountStore: const _EmptyStore(),
            createScout: () => scout,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start scan'));
      await tester.pumpAndSettle();
      expect(find.text('Endpoints checked: 1 of 12'), findsOneWidget);
      final partial = find.text('View partial results');
      await tester.ensureVisible(partial);
      await tester.tap(partial);
      await tester.pumpAndSettle();
      expect(find.text('192.0.2.24:2408'), findsOneWidget);
      expect(
        find.byTooltip('Export profile for 192.0.2.24:2408'),
        findsOneWidget,
      );

      await tester.binding.setSurfaceSize(const Size(1100, 620));
      await tester.pumpAndSettle();
      expect(find.text('Scan results'), findsOneWidget);
      expect(find.text('192.0.2.24:2408'), findsOneWidget);
      expect(scout.starts, 1);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(scout.busy, isFalse);
      expect(find.text('1 of 12 checked · Canceled'), findsOneWidget);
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
    await tester.tap(find.text('Results filters'));
    await tester.pumpAndSettle();
    final nodeField = find.widgetWithText(TextFormField, 'Exclude nodes');
    await tester.enterText(nodeField, 'DME, AMS');
    await tester.pageBack();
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
    await tester.tap(find.text('Results filters'));
    await tester.pumpAndSettle();
    expect(find.text('DME, AMS'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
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

class _FixtureScout extends Scout {
  _FixtureScout() : super(settingsStore: const _MemorySettings());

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
      'complete': 1,
      'working': 1,
      'failed': 0,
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
      ],
    });
  });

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
