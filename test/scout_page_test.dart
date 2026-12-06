import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:warpscout_x/account_store.dart';
import 'package:warpscout_x/main.dart';

void main() {
  for (final (label, size) in [
    ('phone', const Size(360, 800)),
    ('desktop', const Size(1200, 780)),
  ]) {
    testWidgets('Opens settings and About on $label', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(const WarpScout(accountStore: _EmptyStore()));
      await tester.pumpAndSettle();

      expect(find.text('Create account'), findsOneWidget);
      expect(find.text('Import account'), findsOneWidget);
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
    await tester.pumpWidget(const WarpScout(accountStore: _UnavailableStore()));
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
