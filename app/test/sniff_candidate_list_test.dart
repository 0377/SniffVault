import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_sniffing/engine/models/resolve_types.dart';
import 'package:video_sniffing/features/browse/sniff_candidate_list.dart';

Widget _wrap(Widget child) {
  return MaterialApp(home: Scaffold(body: child));
}

void main() {
  testWidgets(
    'candidate panel collapses without showing tokens and delivers the original URL',
    (t) async {
      const url =
          'https://login:pw@example.org/stream.m3u8?sig=test-credential#fragment';
      ResourceCandidate? selected;
      await t.pumpWidget(
        _wrap(
          SniffCandidateList(
            candidates: const [
              ResourceCandidate(id: '1', url: url, kind: MediaKind.hls),
            ],
            onSelect: (v) => selected = v,
          ),
        ),
      );
      expect(find.textContaining('test-credential'), findsNothing);
      expect(find.textContaining('login:'), findsNothing);
      await t.tap(find.text('嗅探候选 1'));
      await t.pumpAndSettle();
      expect(find.byType(ListTile), findsNothing);
      await t.tap(find.text('嗅探候选 1'));
      await t.pumpAndSettle();
      await t.tap(find.text('https://example.org/stream.m3u8'));
      expect(selected?.url, url);
    },
  );
  testWidgets('empty list shrinks to nothing', (tester) async {
    await tester.pumpWidget(
      _wrap(SniffCandidateList(candidates: const [], onSelect: (_) {})),
    );

    expect(find.byType(ListTile), findsNothing);
    expect(tester.getSize(find.byType(SniffCandidateList)), Size.zero);
  });

  testWidgets('W7 tap candidate delivers that url to onSelect', (tester) async {
    const selectedUrl = 'https://cdn/a.m3u8';
    ResourceCandidate? selected;
    await tester.pumpWidget(
      _wrap(
        SniffCandidateList(
          candidates: const [
            ResourceCandidate(
              id: '1',
              url: selectedUrl,
              title: '1080p',
              kind: MediaKind.hls,
            ),
            ResourceCandidate(
              id: '2',
              url: 'https://cdn/b.mp4',
              kind: MediaKind.mp4,
            ),
          ],
          onSelect: (candidate) => selected = candidate,
        ),
      ),
    );

    expect(find.textContaining('2'), findsWidgets);
    expect(find.text('1080p'), findsOneWidget);
    expect(find.text('https://cdn/b.mp4'), findsOneWidget);

    await tester.tap(find.text('1080p'));
    expect(selected?.url, selectedUrl);
  });

  testWidgets('long candidate list does not consume the full column height', (
    tester,
  ) async {
    const aboveKey = Key('above');
    final candidates = [
      for (var i = 0; i < 40; i++)
        ResourceCandidate(
          id: '$i',
          url: 'https://cdn/$i.mp4',
          kind: MediaKind.mp4,
        ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 800,
            child: Column(
              children: [
                Expanded(
                  child: ColoredBox(key: aboveKey, color: Colors.red),
                ),
                SniffCandidateList(candidates: candidates, onSelect: (_) {}),
              ],
            ),
          ),
        ),
      ),
    );

    expect(tester.getSize(find.byKey(aboveKey)).height, greaterThan(250));
    expect(find.byType(ListView), findsOneWidget);
  });
}
