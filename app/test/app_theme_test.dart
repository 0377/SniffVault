import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_sniffing/app.dart';
import 'package:video_sniffing/engine/engine_host.dart';
import 'package:video_sniffing/providers/engine_host_provider.dart';
import 'package:video_sniffing/ui/app_theme.dart';
import 'fakes/fake_engine_repository.dart';
import 'fakes/fake_ready_engine_host.dart';

void main() {
  test('dark theme uses brand accent on night surface', () {
    expect(AppTheme.dark.colorScheme.primary, AppColors.brandAccent);
    expect(AppTheme.dark.colorScheme.surface, AppColors.brandNight);
  });

  testWidgets('engine startup waits for manual retry after an exception', (
    t,
  ) async {
    var attempts = 0;
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          engineHostProvider.overrideWith((ref) async {
            if (++attempts == 1) throw Exception('storage unavailable');
            final host = FakeReadyEngineHost();
            ref.onDispose(host.dispose);
            return host;
          }),
          engineRepositoryProvider.overrideWithValue(FakeEngineRepository()),
        ],
        child: const VideoSniffingApp(),
      ),
    );
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1));
    expect(attempts, 1);
    await t.tap(find.text('重试'));
    await t.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('我的片库'), findsOneWidget);
  });

  for (final fail in [false, true]) {
    testWidgets(
      'dark surfaces survive a light system during startup and ${fail ? "failure" : "library navigation"}',
      (t) async {
        final start = Completer<EngineHost>();
        t.platformDispatcher.platformBrightnessTestValue = Brightness.light;
        addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
        await t.pumpWidget(
          ProviderScope(
            overrides: [
              engineHostProvider.overrideWith((ref) => start.future),
              engineRepositoryProvider.overrideWithValue(
                FakeEngineRepository(),
              ),
            ],
            child: const VideoSniffingApp(),
          ),
        );
        void expectCinema() {
          final theme = Theme.of(t.element(find.byType(Scaffold).first));
          expect(theme.brightness, Brightness.dark);
          expect(theme.scaffoldBackgroundColor, const Color(0xff101115));
          expect(theme.colorScheme.primary, const Color(0xffbba7ff));
        }

        expect(find.textContaining('正在初始化引擎'), findsOneWidget);
        expectCinema();
        if (fail) {
          start.completeError(StateError('startup'));
        } else {
          final host = FakeReadyEngineHost();
          addTearDown(host.dispose);
          start.complete(host);
        }
        await t.pumpAndSettle();
        expect(find.text(fail ? '重试' : '我的片库'), findsOneWidget);
        expectCinema();
        for (final mode in [Brightness.dark, Brightness.light]) {
          t.platformDispatcher.platformBrightnessTestValue = mode;
          await t.pumpAndSettle();
          expectCinema();
        }
      },
    );
  }
}
