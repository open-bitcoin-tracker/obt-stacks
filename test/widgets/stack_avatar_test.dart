import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_bitcoin_tracker/theme/theme.dart';
import 'package:open_bitcoin_tracker/widgets/stack_avatar.dart';

Future<void> _pump(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppThemes.light(),
      home: Scaffold(body: Center(child: child)),
    ),
  );
}

// 1x1 orange PNG encoded as base64 (avoids depending on `package:image`).
const String _tinyPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==';

void main() {
  group('StackAvatar', () {
    testWidgets('renders uppercase first character when imageData is null', (
      tester,
    ) async {
      await _pump(tester, const StackAvatar(name: 'savings'));
      expect(find.text('S'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('uses first grapheme of an emoji name', (tester) async {
      await _pump(tester, const StackAvatar(name: '🚀 Moon'));
      expect(find.text('🚀'), findsOneWidget);
    });

    testWidgets('uses first CJK character', (tester) async {
      await _pump(tester, const StackAvatar(name: '北極星'));
      expect(find.text('北'), findsOneWidget);
    });

    testWidgets('falls back to ? when name is blank', (tester) async {
      await _pump(tester, const StackAvatar(name: '   '));
      expect(find.text('?'), findsOneWidget);
    });

    testWidgets('renders an Image when imageData is set', (tester) async {
      await _pump(
        tester,
        const StackAvatar(name: 'Cold', imageData: _tinyPngBase64),
      );
      expect(find.byType(Image), findsOneWidget);
      // No initial-letter fallback when an image is present.
      expect(find.text('C'), findsNothing);
    });

    testWidgets('invokes onTap when tapped', (tester) async {
      var taps = 0;
      await _pump(tester, StackAvatar(name: 'Cold', onTap: () => taps++));
      await tester.tap(find.byType(StackAvatar));
      expect(taps, 1);
    });
  });
}
