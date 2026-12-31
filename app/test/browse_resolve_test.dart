import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:video_sniffing/engine/models/engine_settings.dart';
import 'package:video_sniffing/engine/models/resolve_types.dart';
import 'package:video_sniffing/engine/models/sniff_types.dart';
import 'package:video_sniffing/features/add/resolve_wizard.dart';
import 'package:video_sniffing/features/browse/browse_screen.dart';
import 'package:video_sniffing/features/browse/cookie_store.dart';
import 'package:video_sniffing/providers/browse_resolve_provider.dart';
import 'package:video_sniffing/providers/browse_session.dart';
import 'package:video_sniffing/providers/device_profile.dart';
import 'package:video_sniffing/providers/engine_host_provider.dart';
import 'package:video_sniffing/providers/settings_provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'fakes/fake_engine_repository.dart';
import 'fakes/fake_webview_platform.dart';

class FakeCookieExporter implements CookieExporter {
  FakeCookieExporter(this.header);

  final String? header;

  @override
  Future<String?> cookieHeaderFor(Uri page) async => header;
}

class _SniffRecordingRepo extends FakeEngineRepository {
  String? lastSniffPageUrl;
  List<SniffEvent>? lastSniffEvents;
  List<ResourceCandidate> sniffResult = const [];

  @override
  List<ResourceCandidate> sniffUrls(
    List<SniffEvent> events, {
    String? pageUrl,
  }) {
    lastSniffEvents = List.of(events);
    lastSniffPageUrl = pageUrl;
    return sniffResult;
  }
}

void main() {
  test(
    'a cookie result from an earlier visit to the same address is discarded',
    () async {
      final fake = FakeEngineRepository();
      final session = BrowseSession(
        repo: fake,
        cookies: FakeCookieExporter('old=1'),
      );
      addTearDown(session.dispose);
      final page = Uri.parse('https://x/watch');
      session.onTopLevelNavigation(page);
      final pending = session.resolveThisPage();
      session.onTopLevelNavigation(page);
      await pending;
      expect(session.auth, isNull);
      expect(session.outcome, isNull);
      expect(fake.lastResolveOpts, isNull);
    },
  );

  testWidgets(
    'continuous page traffic publishes one candidate update per window',
    (tester) async {
      final repo = _SniffRecordingRepo()
        ..sniffResult = const [
          ResourceCandidate(
            id: 'first',
            url: 'https://x/main.mp4',
            kind: MediaKind.mp4,
          ),
        ];
      final session = BrowseSession(
        repo: repo,
        cookies: FakeCookieExporter(null),
      );
      addTearDown(session.dispose);
      session.onTopLevelNavigation(Uri.parse('https://x/watch'));
      var builds = 0;
      session.addListener(() => builds++);
      session.onHookEvent(
        const SniffEvent(
          url: 'https://x/main.mp4',
          initiator: SniffInitiator.media,
        ),
      );
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        session.onHookEvent(
          SniffEvent(
            url: 'https://x/api/$i',
            initiator: SniffInitiator.subResource,
          ),
        );
      }
      expect(session.candidates, hasLength(1));
      expect(builds, 1);
      await tester.pump(BrowseSession.sniffDebounce);
      expect(builds, 1);
      session.applyRouteUrl('https://x/other');
      expect(session.candidates, isEmpty);
      expect(session.sniffEvents, isEmpty);
    },
  );

  test('W8 resolveThisPage passes cookies', () async {
    final fake = FakeEngineRepository();
    final session = BrowseSession(
      repo: fake,
      cookies: FakeCookieExporter('sid=ok'),
    );
    session.currentUrl = Uri.parse('http://x/page');
    await session.resolveThisPage();
    expect(fake.lastResolveOpts?.cookies, 'sid=ok');
  });

  test('resolveThisPage with null cookies still calls resolveUrl', () async {
    final fake = FakeEngineRepository();
    final session = BrowseSession(
      repo: fake,
      cookies: FakeCookieExporter(null),
    );
    session.currentUrl = Uri.parse('http://x/page');
    await session.resolveThisPage();
    expect(fake.lastResolveOpts?.cookies, isNull);
    expect(fake.lastResolveOpts?.referer, 'http://x/page');
  });

  test('W9 browse enqueueSingle receives session auth', () async {
    final fake = FakeEngineRepository();
    final session = BrowseSession(
      repo: fake,
      cookies: FakeCookieExporter('sid=ok'),
    );
    session.currentUrl = Uri.parse('http://x/page');
    await session.resolveThisPage();

    fake.enqueueSingle(title: 't', url: 'http://x/v.mp4', auth: session.auth);

    expect(fake.lastEnqueueAuth?.cookies, 'sid=ok');
    expect(fake.lastEnqueueAuth?.referer, 'http://x/page');
  });

  testWidgets('W9 add page enqueueSingle does not pass auth', (tester) async {
    final fake = FakeEngineRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ResolveWizard(
            outcome: ResolveOutcomeSingle(
              ResourceCandidate(
                id: '1',
                url: 'https://x/y.mp4',
                kind: MediaKind.mp4,
              ),
            ),
            enqueueSingle: fake.enqueueSingle,
            onEnqueue: (_) async {},
          ),
        ),
      ),
    );

    await tester.tap(find.text('下载'));
    await tester.pump();

    expect(fake.lastEnqueueAuth, isNull);
  });

  testWidgets('W9 browse wizard enqueueSingle passes session auth', (
    tester,
  ) async {
    final fake = FakeEngineRepository();
    final session = BrowseSession(
      repo: fake,
      cookies: FakeCookieExporter('sid=ok'),
    );
    session.currentUrl = Uri.parse('http://x/page');
    await session.resolveThisPage();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ResolveWizard(
            outcome: session.outcome!.outcome,
            auth: session.auth,
            enqueueSingle: fake.enqueueSingle,
            onEnqueue: (_) async {},
          ),
        ),
      ),
    );

    await tester.tap(find.text('下载'));
    await tester.pump();

    expect(fake.lastEnqueueAuth?.cookies, 'sid=ok');
    expect(fake.lastEnqueueAuth?.referer, 'http://x/page');
  });

  testWidgets('top-level URL change clears accumulator', (tester) async {
    final session = BrowseSession(
      repo: FakeEngineRepository(),
      cookies: FakeCookieExporter('sid=ok'),
    );
    session.currentUrl = Uri.parse('http://x/page');
    session.onHookEvent(
      const SniffEvent(url: 'http://x/a.m3u8', initiator: SniffInitiator.media),
    );

    session.onTopLevelNavigation(Uri.parse('http://x/other'));

    expect(session.currentUrl, Uri.parse('http://x/other'));
    expect(session.sniffEvents, isEmpty);
    expect(session.candidates, isEmpty);
  });

  testWidgets('hook events debounce 300ms then sniffUrls', (tester) async {
    final fake = _SniffRecordingRepo();
    fake.sniffResult = const [
      ResourceCandidate(id: '1', url: 'http://x/a.m3u8', kind: MediaKind.hls),
    ];
    final session = BrowseSession(
      repo: fake,
      cookies: FakeCookieExporter('sid=ok'),
    );
    session.currentUrl = Uri.parse('http://x/page');
    session.onHookEvent(
      const SniffEvent(url: 'http://x/a.m3u8', initiator: SniffInitiator.media),
    );

    await tester.pump(const Duration(milliseconds: 299));
    expect(fake.lastSniffPageUrl, isNull);
    expect(session.candidates, isEmpty);

    await tester.pump(const Duration(milliseconds: 1));
    expect(fake.lastSniffPageUrl, 'http://x/page');
    expect(fake.lastSniffEvents, isNotEmpty);
    expect(session.candidates, fake.sniffResult);
  });

  testWidgets('browse wizard NeedsBrowser does not pass onOpenBrowser', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          engineRepositoryProvider.overrideWithValue(FakeEngineRepository()),
          settingsProvider.overrideWith((ref) => EngineSettings.defaults),
          browseResolveProvider.overrideWith(
            (ref) => const BrowseResolveArgs(
              outcome: ResolveOutcomeNeedsBrowser(reason: 'auth_required'),
            ),
          ),
        ],
        child: const MaterialApp(home: BrowseWizardPage()),
      ),
    );

    expect(find.textContaining('需要在内置浏览中打开'), findsOneWidget);
    expect(find.text('打开内置浏览'), findsNothing);
    expect(find.text('返回'), findsOneWidget);
  });

  testWidgets('/browse?url= parses for load without WebView', (tester) async {
    final session = BrowseSession(
      repo: FakeEngineRepository(),
      cookies: FakeCookieExporter('sid=ok'),
    );
    final encoded = Uri.encodeQueryComponent('https://example.com/watch');
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(
          routerConfig: GoRouter(
            initialLocation: '/browse?url=$encoded',
            routes: [
              GoRoute(
                path: '/browse',
                builder: (_, _) => BrowseScreen(session: session),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(session.pendingLoadUrl, Uri.parse('https://example.com/watch'));
    expect(session.currentUrl, Uri.parse('https://example.com/watch'));
  });

  testWidgets('invalid /browse?url= is not loaded', (tester) async {
    final session = BrowseSession(
      repo: FakeEngineRepository(),
      cookies: FakeCookieExporter('sid=ok'),
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(
          routerConfig: GoRouter(
            initialLocation:
                '/browse?url=${Uri.encodeQueryComponent('javascript:alert(1)')}',
            routes: [
              GoRoute(
                path: '/browse',
                builder: (_, _) => BrowseScreen(session: session),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(session.pendingLoadUrl, isNull);
    expect(session.currentUrl, isNull);
  });

  testWidgets('query url loadRequest runs after BrowseScreen already mounted', (
    tester,
  ) async {
    final session = BrowseSession(
      repo: FakeEngineRepository(),
      cookies: FakeCookieExporter('sid=ok'),
    );
    final platform = WebViewPlatform.instance! as FakeWebViewPlatform;
    final target = Uri.parse('https://example.com/watch');
    final router = GoRouter(
      initialLocation: '/library',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, navigationShell) => navigationShell,
          branches: [
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/library',
                  builder: (_, _) => const Text('library'),
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/browse',
                  builder: (_, _) => BrowseScreen(session: session),
                ),
              ],
            ),
          ],
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [isTelevisionProvider.overrideWith((ref) async => false)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();
    await tester.pump();

    router.go('/browse');
    await tester.pump();
    await tester.pump();

    expect(platform.lastController, isNotNull);
    expect(platform.lastController!.loadedUris, isEmpty);

    router.go('/browse?url=${Uri.encodeQueryComponent(target.toString())}');
    await tester.pump();
    await tester.pump();

    expect(platform.lastController!.loadedUris, contains(target));
  });

  testWidgets('setUserAgent is not repeated on sniff rebuilds', (tester) async {
    final platform = WebViewPlatform.instance! as FakeWebViewPlatform;
    final session = BrowseSession(
      repo: FakeEngineRepository(),
      cookies: FakeCookieExporter('sid=ok'),
    );
    final container = ProviderContainer(
      overrides: [
        isTelevisionProvider.overrideWith((ref) async => false),
        engineRepositoryProvider.overrideWithValue(FakeEngineRepository()),
        browseSessionProvider.overrideWith((ref) => session),
        settingsProvider.overrideWith(
          (ref) => EngineSettings.defaults.copyWith(userAgent: 'VS-Test/1'),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: GoRouter(
            initialLocation: '/browse',
            routes: [
              GoRoute(path: '/browse', builder: (_, _) => const BrowseScreen()),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(platform.lastController?.lastUserAgent, 'VS-Test/1');
    expect(platform.lastController?.setUserAgentCount, 1);

    session.onHookEvent(
      const SniffEvent(url: 'http://x/a.mp4', initiator: SniffInitiator.media),
    );
    await tester.pump();
    expect(platform.lastController?.setUserAgentCount, 1);
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets(
    'floating view is detached when its branch is hidden and keeps its controller',
    (tester) async {
      final session = BrowseSession(
        repo: FakeEngineRepository(),
        cookies: FakeCookieExporter(null),
      );
      final active = ValueNotifier(true);
      addTearDown(active.dispose);
      final router = GoRouter(
        initialLocation: '/browse',
        routes: [
          GoRoute(
            path: '/browse',
            builder: (_, _) => ValueListenableBuilder<bool>(
              valueListenable: active,
              builder: (_, enabled, child) =>
                  TickerMode(enabled: enabled, child: child!),
              child: BrowseScreen(session: session),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(child: MaterialApp.router(routerConfig: router)),
      );
      await tester.pumpAndSettle();
      final platform = WebViewPlatform.instance! as FakeWebViewPlatform;
      final controller = platform.lastController;
      expect(find.byType(WebViewWidget), findsOneWidget);
      active.value = false;
      await tester.pump();
      expect(find.byType(WebViewWidget, skipOffstage: false), findsNothing);
      active.value = true;
      await tester.pumpAndSettle();
      expect(find.byType(WebViewWidget), findsOneWidget);
      expect(platform.lastController, same(controller));
    },
    skip: !Platform.isWindows,
  );

  testWidgets('BrowseScreen watches browseSessionProvider candidates', (
    tester,
  ) async {
    final fake = _SniffRecordingRepo();
    fake.sniffResult = const [
      ResourceCandidate(id: '1', url: 'http://x/a.m3u8', kind: MediaKind.hls),
    ];
    final session = BrowseSession(
      repo: fake,
      cookies: FakeCookieExporter('sid=ok'),
    );
    session.currentUrl = Uri.parse('http://x/page');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          browseSessionProvider.overrideWith((ref) => session),
          settingsProvider.overrideWith((ref) => EngineSettings.defaults),
        ],
        child: MaterialApp.router(
          routerConfig: GoRouter(
            initialLocation: '/browse',
            routes: [
              GoRoute(path: '/browse', builder: (_, _) => const BrowseScreen()),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(WebViewWidget), findsOneWidget);
    expect(find.text('嗅探候选 1'), findsNothing);

    session.onHookEvent(
      const SniffEvent(url: 'http://x/a.m3u8', initiator: SniffInitiator.media),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('嗅探候选 1'), findsOneWidget);
    expect(find.text('http://x/a.m3u8'), findsOneWidget);
  });

  testWidgets('tap sniff candidate opens wizard and enqueue keeps cookies', (
    tester,
  ) async {
    final fake = FakeEngineRepository();
    fake.sniffResults = const [
      ResourceCandidate(id: '1', url: 'http://x/a.m3u8', kind: MediaKind.hls),
    ];
    final session = BrowseSession(
      repo: fake,
      cookies: FakeCookieExporter('sid=ok'),
    );
    session.currentUrl = Uri.parse('http://x/page');
    session.candidates = fake.sniffResults;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          engineRepositoryProvider.overrideWithValue(fake),
          settingsProvider.overrideWith((ref) => EngineSettings.defaults),
          browseSessionProvider.overrideWith((ref) => session),
        ],
        child: MaterialApp.router(
          routerConfig: GoRouter(
            initialLocation: '/browse',
            routes: [
              GoRoute(
                path: '/browse',
                builder: (_, _) => BrowseScreen(session: session),
                routes: [
                  GoRoute(
                    path: 'wizard',
                    builder: (_, _) => const BrowseWizardPage(),
                  ),
                ],
              ),
              GoRoute(path: '/tasks', builder: (_, _) => const Text('tasks')),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('http://x/a.m3u8'));
    await tester.pumpAndSettle();

    expect(find.text('下载'), findsOneWidget);
    expect(find.text('确认下载'), findsOneWidget);
    expect(fake.lastResolveOpts?.cookies, 'sid=ok');
    expect(fake.lastResolveOpts?.referer, 'http://x/page');
    expect(fake.lastResolveOpts?.pageUrl, 'http://x/page');

    await tester.tap(find.text('下载'));
    await tester.pumpAndSettle();

    expect(fake.lastEnqueueAuth?.cookies, 'sid=ok');
    expect(fake.lastEnqueueAuth?.referer, 'http://x/page');
  });
}
