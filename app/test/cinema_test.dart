import 'package:video_sniffing/providers/tasks_provider.dart';
import 'package:video_sniffing/features/library/widgets/resume_banner.dart';
import 'package:video_sniffing/features/tasks/widgets/task_tile.dart';
import 'package:video_sniffing/engine/models/download_task.dart';
import 'package:video_sniffing/engine/models/task_status.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_sniffing/engine/models/library_episode.dart';
import 'package:video_sniffing/engine/models/library_item.dart';
import 'package:video_sniffing/engine/models/library_item_kind.dart';
import 'package:video_sniffing/providers/device_profile.dart';
import 'package:video_sniffing/providers/engine_host_provider.dart';
import 'package:video_sniffing/router.dart';
import 'package:video_sniffing/ui/app_theme.dart';
import 'fakes/fake_engine_repository.dart';
import 'fakes/fake_ready_engine_host.dart';

void main() {
  Future<void> start(
    WidgetTester t,
    Size size, {
    bool tv = false,
    bool featureLength = false,
    bool multipleRecent = false,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(t.view.reset);
    final repo =
        FakeEngineRepository(
            libraryItems: const [
              LibraryItem(
                id: 'a',
                kind: LibraryItemKind.series,
                title: '夜航',
                createdAtMs: 1,
              ),
              LibraryItem(
                id: 'b',
                kind: LibraryItemKind.single,
                title: '星空',
                createdAtMs: 2,
              ),
            ],
          )
          ..episodesByItemId = {
            if (multipleRecent)
              'b': [
                const LibraryEpisode(
                  id: 'feature',
                  itemId: 'b',
                  index: 1,
                  title: '星空',
                  filePath: '/x/feature.mp4',
                  positionMs: 25000,
                  durationMs: 120000,
                ),
              ],
            'a': [
              for (int i = 1; i <= 6; i++)
                LibraryEpisode(
                  id: 'ep$i',
                  itemId: 'a',
                  index: i,
                  title: i == 3 ? 'secret.mp4' : '第0$i集',
                  filePath: '/x/private.mp4',
                  positionMs: i == 3 ? (featureLength ? 3900000 : 65000) : 0,
                  durationMs: featureLength ? 7800000 : null,
                ),
            ],
          };
    final scope = ProviderContainer(
      overrides: [
        engineHostProvider.overrideWith((ref) async => FakeReadyEngineHost()),
        engineRepositoryProvider.overrideWithValue(repo),
        isTelevisionProvider.overrideWith((ref) async => tv),
      ],
    );
    addTearDown(scope.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp.router(
          theme: AppTheme.dark,
          routerConfig: scope.read(appRouterProvider),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets(
    'desktop releases frozen library on interruption and after transitions',
    (t) async {
      await start(t, const Size(1440, 900));
      final scope = ProviderScope.containerOf(
        t.element(find.byType(MaterialApp)),
      );
      final router = scope.read(appRouterProvider);
      bool frozen() => t
          .widgetList<SnapshotWidget>(
            find.byType(SnapshotWidget, skipOffstage: false),
          )
          .any((w) => w.controller.allowSnapshotting);
      expect(frozen(), isFalse);
      router.push('/library/a');
      await t.pump();
      await t.pump(const Duration(milliseconds: 64));
      expect(frozen(), isTrue);
      router.pop();
      await t.pumpAndSettle();
      expect(frozen(), isFalse);
      router.go('/tasks');
      await t.pump();
      await t.pump(const Duration(milliseconds: 40));
      expect(frozen(), isTrue);
      router.go('/library');
      await t.pumpAndSettle();
      expect(frozen(), isFalse);
      router.go('/tasks');
      await t.pumpAndSettle();
      expect(frozen(), isFalse);
      router.go('/library');
      await t.pumpAndSettle();
      // Switching tabs can mute a detail transition before it completes.
      router.push('/library/a');
      await t.pump();
      await t.pump(const Duration(milliseconds: 64));
      expect(frozen(), isTrue);
      router.go('/tasks');
      await t.pumpAndSettle();
      expect(frozen(), isFalse);
      router.go('/library');
      await t.pumpAndSettle();
      expect(frozen(), isFalse);
      router.go('/tasks');
      await t.pumpAndSettle();
      router.go('/library');
      await t.pump();
      await t.pump(const Duration(milliseconds: 40));
      expect(frozen(), isTrue);
      final touch = await t.startGesture(const Offset(1000, 750));
      expect(frozen(), isFalse);
      await touch.up();
      await t.pumpAndSettle();
      t.view.physicalSize = const Size(402, 874);
      router.go('/library');
      await t.pumpAndSettle();
      router.push('/library/a');
      await t.pump();
      await t.pump(const Duration(milliseconds: 48));
      expect(frozen(), isFalse);
      await t.pumpAndSettle();
    },
  );

  testWidgets(
    'library restores live painting for keys, scrolling and large displays',
    (t) async {
      await start(t, const Size(1440, 900));
      final router = ProviderScope.containerOf(
        t.element(find.byType(MaterialApp)),
      ).read(appRouterProvider);
      bool frozen() => t
          .widgetList<SnapshotWidget>(
            find.byType(SnapshotWidget, skipOffstage: false),
          )
          .any((w) => w.controller.allowSnapshotting);
      Future<void> enter() async {
        router.go('/tasks');
        await t.pumpAndSettle();
        router.go('/library');
        await t.pump();
        await t.pump(const Duration(milliseconds: 40));
      }

      await enter();
      expect(frozen(), isTrue);
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      expect(frozen(), isFalse);
      await t.pumpAndSettle();
      await enter();
      expect(frozen(), isTrue);
      await t.sendEventToBinding(
        const PointerScrollEvent(
          position: Offset(1000, 750),
          scrollDelta: Offset(0, 120),
        ),
      );
      expect(frozen(), isFalse);
      await t.pumpAndSettle();
      t.view.physicalSize = const Size(3840, 2160);
      await enter();
      expect(frozen(), isFalse);
      await t.pumpAndSettle();
    },
  );

  testWidgets('resume swipe and desktop arrows wrap without stale progress', (
    t,
  ) async {
    await start(t, const Size(402, 874), multipleRecent: true);
    final banner = find.byType(ResumeBanner);
    Finder title(String value) =>
        find.descendant(of: banner, matching: find.text(value));
    expect(title('星空'), findsOneWidget);
    expect(title('00:25 / 02:00'), findsOneWidget);
    await t.drag(banner, const Offset(-160, 0));
    await t.pumpAndSettle();
    expect(title('夜航'), findsOneWidget);
    expect(title('01:05'), findsOneWidget);
    expect(title('00:25 / 02:00'), findsNothing);
    await t.drag(banner, const Offset(160, 0));
    await t.pumpAndSettle();
    expect(title('星空'), findsOneWidget);
    t.view.physicalSize = const Size(1440, 900);
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('上一部'));
    await t.pump(const Duration(milliseconds: 32));
    await t.tap(find.byTooltip('下一部'));
    await t.pumpAndSettle();
    expect(title('星空'), findsOneWidget);
    expect(title('00:25 / 02:00'), findsOneWidget);
    expect(title('夜航'), findsNothing);
  });

  testWidgets(
    'late progress cannot replace a paused row or contribute to total speed',
    (t) async {
      await start(t, const Size(390, 660));
      final scope = ProviderScope.containerOf(
        t.element(find.byType(MaterialApp)),
      );
      final repo = scope.read(engineRepositoryProvider) as FakeEngineRepository;
      DownloadTask task(TaskStatus status) => DownloadTask(
        id: 'a',
        title: '电影',
        sourceUrl: 'https://example.org/a.mp4',
        status: status,
        progressBytes: 100000,
        totalBytes: 300000,
        createdAtMs: 1,
        updatedAtMs: 2,
      );
      repo.tasks = [task(TaskStatus.paused)];
      scope.invalidate(tasksProvider);
      await t.tap(find.text('任务'));
      await t.pumpAndSettle();
      scope.read(progressProvider.notifier).state = {
        'a': (task: task(TaskStatus.running), speed: 1048576),
      };
      await t.pumpAndSettle();
      expect(
        t.widget<TaskTile>(find.byType(TaskTile)).task.status,
        TaskStatus.paused,
      );
      expect(find.textContaining('/s'), findsNothing);
    },
  );

  testWidgets(
    'speed updates only replace the active row, preserve log state and shelf offset',
    (t) async {
      await start(t, const Size(390, 660));
      final scope = ProviderScope.containerOf(
        t.element(find.byType(MaterialApp)),
      );
      final repo = scope.read(engineRepositoryProvider) as FakeEngineRepository;
      DownloadTask task(String id) => DownloadTask(
        id: id,
        title: '电影$id',
        sourceUrl: 'https://example.org/$id.mp4',
        status: TaskStatus.running,
        progressBytes: 100000,
        totalBytes: 300000,
        createdAtMs: 1,
        updatedAtMs: 2,
      );
      repo.tasks = [task('a'), task('b')];
      scope.invalidate(tasksProvider);
      await t.drag(
        find.byKey(const Key('library_list')),
        const Offset(0, -200),
      );
      await t.pumpAndSettle();
      final offset = t.getTopLeft(find.text('星空'));
      await t.tap(find.text('任务'));
      await t.pumpAndSettle();
      await t.tap(find.text('下载日志'));
      await t.pumpAndSettle();
      final other = t.widgetList<TaskTile>(find.byType(TaskTile)).last;
      scope.read(progressProvider.notifier).state = {
        'a': (task: task('a'), speed: 1048576),
      };
      await t.pumpAndSettle();
      expect(t.widgetList<TaskTile>(find.byType(TaskTile)).last, same(other));
      expect(find.textContaining('/s'), findsNWidgets(2));
      await t.tap(find.text('片库'));
      await t.pumpAndSettle();
      expect(t.getTopLeft(find.text('星空')), offset);
      await t.tap(find.text('任务'));
      await t.pumpAndSettle();
      expect(find.text('暂无日志'), findsOneWidget);
    },
  );
  testWidgets('TV remote restores focus on return and hides sender actions', (
    t,
  ) async {
    await start(t, const Size(1280, 720), tv: true);
    expect(find.text('浏览'), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await t.pumpAndSettle();
    expect(find.text('第 3 集'), findsOneWidget);
    expect(find.text('投送'), findsNothing);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await t.pumpAndSettle();
    expect(find.text('第 3 集'), findsOneWidget);
  });
  testWidgets(
    'desktop shelf has storage, debounced local search, sort and list',
    (t) async {
      await start(t, const Size(1440, 900));
      expect(find.text('本机存储'), findsOneWidget);
      expect(find.text('我的片库'), findsOneWidget);
      expect(
        t.getTopLeft(find.text('星空')).dx,
        lessThan(t.getTopLeft(find.text('夜航').last).dx),
      );
      await t.enterText(find.byType(TextField), '夜');
      await t.pump(const Duration(milliseconds: 80));
      expect(find.text('星空'), findsOneWidget);
      await t.pumpAndSettle(const Duration(milliseconds: 250));
      expect(find.text('星空'), findsNothing);
      await t.tap(find.byTooltip('清空搜索'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('列表视图'));
      await t.pumpAndSettle();
      expect(find.text('星空'), findsOneWidget);
      await t.tap(find.text('最近添加'));
      await t.pumpAndSettle();
      await t.tap(find.text('名称'));
      await t.pumpAndSettle();
      expect(
        t.getTopLeft(find.text('夜航').last).dy,
        lessThan(t.getTopLeft(find.text('星空')).dy),
      );
    },
  );
  testWidgets(
    'phone resume without season or duration, detail hides file names',
    (t) async {
      await start(t, const Size(402, 874));
      expect(find.text('第 3 集'), findsOneWidget);
      expect(find.text('01:05'), findsOneWidget);
      await t.tap(find.text('夜航').last);
      await t.pumpAndSettle();
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.text('继续播放第 3 集'), findsOneWidget);
      expect(find.textContaining('.mp4'), findsNothing);
      expect(find.text('第 1 集'), findsOneWidget);
      await t.tap(find.text('正序'));
      await t.pumpAndSettle();
      expect(
        t.getTopLeft(find.text('第 6 集')).dy,
        lessThan(t.getTopLeft(find.text('第 4 集')).dy),
      );
    },
  );
  testWidgets(
    'touch starts poster feedback in the first frame and honours reduced motion',
    (t) async {
      await start(t, const Size(402, 874));
      final card = find.text('星空');
      final animation = find
          .ancestor(of: card, matching: find.byType(AnimatedScale))
          .first;
      final press = await t.startGesture(t.getCenter(card));
      await t.pump();
      expect(t.widget<AnimatedScale>(animation).scale, lessThan(1));
      await t.pump(const Duration(milliseconds: 32));
      final scale = t.widget<ScaleTransition>(
        find
            .descendant(of: animation, matching: find.byType(ScaleTransition))
            .first,
      );
      expect(scale.scale.value, lessThan(1));
      await press.cancel();
      await t.pumpAndSettle();
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await t.pumpAndSettle();
      expect(t.widget<AnimatedScale>(animation).duration, Duration.zero);
    },
  );
  testWidgets('quick switches end in tasks and add link can clear', (t) async {
    await start(t, const Size(320, 640));
    for (final name in ['任务', '片库', '添加', '任务']) {
      await t.tap(find.text(name).last);
      await t.pump(const Duration(milliseconds: 30));
    }
    await t.pumpAndSettle();
    expect(find.text('下载任务'), findsOneWidget);
    await t.tap(find.text('添加').last);
    await t.pumpAndSettle();
    await t.enterText(
      find.byKey(const Key('add_url_field')),
      'https://example.org',
    );
    await t.pump();
    await t.tap(find.byTooltip('清空链接'));
    await t.pump();
    expect(find.text('https://example.org'), findsNothing);
    expect(find.text('粘贴'), findsOneWidget);
  });

  testWidgets(
    'narrow shelf supports maximum scaling with sort and resume controls',
    (t) async {
      t.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await start(t, const Size(320, 740));
      expect(find.byTooltip('排序').hitTestable(), findsOneWidget);
      expect(find.text('继续播放').hitTestable(), findsOneWidget);
    },
  );
  testWidgets('narrow large text fits hour-long playback timestamps', (
    t,
  ) async {
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await start(t, const Size(320, 740), featureLength: true);
    expect(t.takeException(), isNull);
    expect(find.text('1:05:00 / 2:10:00'), findsOneWidget);
    expect(find.text('继续播放').hitTestable(), findsOneWidget);
    await t.ensureVisible(find.text('夜航').last);
    await t.pumpAndSettle();
    await t.tap(find.text('夜航').last.hitTestable());
    await t.pumpAndSettle();
    expect(find.text('继续播放第 3 集'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('narrow windows and large fonts preserve actions and progress', (
    t,
  ) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await start(t, const Size(320, 640));

    await t.tap(find.text('添加'));
    await t.pumpAndSettle();
  });
}
