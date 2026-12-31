import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_sniffing/engine/models/resolve_types.dart';
import 'package:video_sniffing/features/add/resolve_wizard.dart';
import 'package:video_sniffing/features/browse/browse_chrome.dart';

void main() {
  const a = ResourceCandidate(
    id: 'a',
    url: 'https://example.test/a.m3u8',
    kind: MediaKind.hls,
  );
  const b = ResourceCandidate(
    id: 'b',
    url: 'https://example.test/b.m3u8',
    kind: MediaKind.hls,
  );
  ResolveUrlResult variant(String label) => ResolveUrlResult(
    outcome: ResolveOutcomeSingle(
      ResourceCandidate(
        id: label,
        url: 'https://example.test/$label.m3u8',
        kind: MediaKind.hls,
        quality: Quality(label: label),
      ),
    ),
  );
  Widget wrap(List<ResourceCandidate> sources, ResolveHlsCallback resolve) =>
      MaterialApp(
        home: Scaffold(
          body: ResolveWizard(
            outcome: ResolveOutcomeCandidates(sources),
            resolveHls: resolve,
            onEnqueue: (_) async {},
          ),
        ),
      );
  testWidgets('quality failure should stop loading', (t) async {
    await t.pumpWidget(
      wrap(
        [a],
        (_) async =>
            throw Exception('not a master playlist: no variants found'),
      ),
    );
    await t.pump(const Duration(seconds: 1));
    expect(find.text('重试'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });
  testWidgets('late response A should not replace selection B', (t) async {
    final first = Completer<ResolveUrlResult>();
    await t.pumpWidget(
      wrap([
        a,
        b,
      ], (url) async => url == a.url ? await first.future : variant('720p')),
    );
    await t.tap(find.text(a.url));
    await t.pump();
    await t.tap(find.text(b.url));
    await t.pumpAndSettle();
    expect(find.text('720p'), findsOneWidget);
    first.complete(variant('1080p'));
    await t.pump();
    await t.pump();
    expect(find.text('720p'), findsOneWidget);
  });
  testWidgets('retry a direct HLS playlist and enqueue the actual URL', (
    t,
  ) async {
    var attempts = 0;
    String? downloaded;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ResolveWizard(
            outcome: const ResolveOutcomeCandidates([a]),
            onEnqueue: (_) async {},
            enqueueSingle:
                ({
                  required title,
                  required url,
                  qualityLabel,
                  auth,
                  posterUrl,
                }) {
                  downloaded = url;
                  return 'id';
                },
            resolveHls: (_) async {
              if (attempts++ == 0) throw Exception('offline');
              return const ResolveUrlResult(outcome: ResolveOutcomeSingle(a));
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('重试'));
    await t.pumpAndSettle();
    await t.tap(find.text('下载'));
    await t.pump();
    expect(downloaded, a.url);
  });
  testWidgets('selected variant uses its own URL even for duplicate labels', (
    t,
  ) async {
    const low = ResourceCandidate(
      id: 'low',
      url: 'https://media.test/low.m3u8',
      kind: MediaKind.hls,
      quality: Quality(label: '720p', bandwidth: 1000000),
    );
    const high = ResourceCandidate(
      id: 'high',
      url: 'https://media.test/high.m3u8',
      kind: MediaKind.hls,
      quality: Quality(label: '720p', bandwidth: 2000000),
    );
    String? downloaded;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ResolveWizard(
            outcome: const ResolveOutcomeCandidates([a]),
            onEnqueue: (_) async {},
            enqueueSingle:
                ({
                  required title,
                  required url,
                  qualityLabel,
                  auth,
                  posterUrl,
                }) {
                  downloaded = url;
                  return 'id';
                },
            resolveHls: (_) async => const ResolveUrlResult(
              outcome: ResolveOutcomeCandidates([low, high]),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('1000 kbps'), findsOneWidget);
    expect(find.text('2000 kbps'), findsOneWidget);
    await t.tap(find.text('720p').first);
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('下载'));
    await t.tap(find.text('下载'));
    await t.pump();
    expect(downloaded, low.url);
  });

  testWidgets('an unnamed series requires a title before enqueue', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ResolveWizard(
            outcome: const ResolveOutcomeEpisodeList(
              EpisodeList(
                title: '',
                episodes: [
                  Episode(
                    index: 1,
                    title: '第一集',
                    url: 'https://example.test/1',
                    qualityOptions: [],
                  ),
                ],
              ),
            ),
            onEnqueue: (_) async {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    await t.enterText(find.byKey(const Key('resolve_series_title')), '剧名');
    await t.pump();
    expect(
      t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
  });
  testWidgets('do not resolve previous page after typing a different address', (
    t,
  ) async {
    var submitted = false, resolved = false;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BrowseChrome(
            url: a.url,
            onSubmit: (_) => submitted = true,
            onResolvePage: () => resolved = true,
          ),
        ),
      ),
    );
    await t.enterText(find.byType(TextField), b.url);
    await t.pump();
    await t.tap(find.byKey(const Key('browse_resolve_page')));
    await t.pump();
    expect(submitted, isTrue);
    expect(resolved, isFalse);
  });
}
