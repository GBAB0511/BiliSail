import 'package:bilisail/app/shell.dart';
import 'package:bilisail/app/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _loadFonts() async {
  final loader = FontLoader('Douyin Sans')
    ..addFont(rootBundle.load('assets/fonts/douyin_sans/DouyinSansBold.ttf'));
  await loader.load();
}

void main() {
  testWidgets('header golden shots', (tester) async {
    await _loadFonts();
    tester.view.devicePixelRatio = 1;
    for (final size in [
      const Size(1600, 900),
      const Size(1280, 820),
      const Size(1000, 760),
      const Size(820, 900),
      const Size(600, 900),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: BiliTheme.light(),
            home: BiliAppShell(
              location: '/',
              accountBuilder: (_) => const SizedBox(
                width: 32,
                height: 32,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(0xFFFF9CB0),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              pageBuilder: (context, tab) => const Center(
                child: Text('PAGE CONTENT'),
              ),
              child: const SizedBox.shrink(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(BiliAppShell),
        matchesGoldenFile('tmp_shots/header_${size.width.toInt()}.png'),
      );
    }
  });
}
