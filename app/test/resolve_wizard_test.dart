import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_sniffing/engine/models/resolve_types.dart';
import 'package:video_sniffing/features/add/resolve_wizard.dart';

Widget _wrap(ResolveOutcome outcome) {
  return MaterialApp(
    home: Scaffold(
      body: ResolveWizard(outcome: outcome, onEnqueue: (_) async {}),
    ),
  );
}

void main() {
  testWidgets('keyboard leaves a scrollable series picker on a short window', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 480);
    t.view.devicePixelRatio = 1;
    t.view.viewInsets = const FakeViewPadding(bottom: 260);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      _wrap(
        ResolveOutcomeEpisodeList(
          EpisodeList(
            title: '短剧',
            episodes: [
              for (int i = 1; i <= 80; i++)
                Episode(
                  index: i,
                  title: 'E$i',
                  url: 'https://example.org/$i',
                  qualityOptions: [],
                ),
            ],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('第 1 集').hitTestable(), findsOneWidget);
    expect(find.text('第 80 集'), findsNothing);
    await t.drag(find.text('第 1 集'), const Offset(0, -160));
    await t.pumpAndSettle();
    expect(find.text('下载').hitTestable(), findsOneWidget);
  });
  testWidgets(
    'multi-select hides generated labels, deselects and reselects all',
    (t) async {
      await t.pumpWidget(
        _wrap(
          ResolveOutcomeEpisodeList(
            EpisodeList(
              title: '剧集',
              episodes: [
                for (int i = 1; i <= 3; i++)
                  Episode(
                    index: i,
                    title: 'E$i',
                    url: 'https://example.org/$i',
                    qualityOptions: [],
                  ),
              ],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('E1'), findsNothing);
      await t.tap(find.text('取消全选'));
      await t.pump();
      expect(find.text('0/3'), findsOneWidget);
      await t.tap(find.text('全选'));
      await t.pump();
      expect(find.text('3/3'), findsOneWidget);
    },
  );
  testWidgets('W1 Single shows download button', (tester) async {
    await tester.pumpWidget(
      _wrap(
        ResolveOutcomeSingle(
          ResourceCandidate(
            id: '1',
            url: 'https://x/y.mp4',
            kind: MediaKind.mp4,
          ),
        ),
      ),
    );
    expect(find.text('下载'), findsOneWidget);
    expect(find.text('x · MP4'), findsOneWidget);
  });

  testWidgets('W1 Candidates shows quality picker', (tester) async {
    await tester.pumpWidget(
      _wrap(
        ResolveOutcomeCandidates([
          ResourceCandidate(
            id: '1',
            url: 'https://x/a.m3u8',
            kind: MediaKind.hls,
          ),
        ]),
      ),
    );
    expect(find.textContaining('清晰度'), findsOneWidget);
  });

  testWidgets('W1 EpisodeList shows multi select', (tester) async {
    await tester.pumpWidget(
      _wrap(
        ResolveOutcomeEpisodeList(
          EpisodeList(
            title: 'Series',
            episodes: [
              Episode(
                index: 1,
                title: 'E1',
                url: 'https://x/1',
                qualityOptions: [],
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.textContaining('选择分集'), findsOneWidget);
  });

  testWidgets('W1 NeedsBrowser shows browser hint', (tester) async {
    await tester.pumpWidget(
      _wrap(const ResolveOutcomeNeedsBrowser(reason: 'auth_required')),
    );
    expect(find.textContaining('需要在内置浏览中打开'), findsOneWidget);
    expect(find.text('打开内置浏览'), findsNothing);
    expect(find.text('返回'), findsOneWidget);
  });

  testWidgets('W5 open browse button when callback set', (tester) async {
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ResolveWizard(
            outcome: const ResolveOutcomeNeedsBrowser(reason: 'auth_required'),
            onEnqueue: (_) async {},
            onOpenBrowser: () => opened = true,
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开内置浏览'));
    expect(opened, isTrue);
  });
}
