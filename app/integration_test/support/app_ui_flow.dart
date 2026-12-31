import 'dart:convert';
import 'package:media_kit_video/media_kit_video.dart';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_sniffing/app.dart';
import 'package:video_sniffing/engine/engine_host.dart';
import 'package:video_sniffing/engine/models/task_status.dart';
import 'package:video_sniffing/engine/native_bindings.dart';
import 'package:video_sniffing/providers/engine_host_provider.dart';
import 'package:video_sniffing/providers/engine_repository.dart';
import 'package:video_sniffing/router.dart';

import 'playable_mp4.dart';
import 'test_pump.dart';

String? _activeDataDir;
HttpServer? _fixtureServer;

Future<String> _createIsolatedDataDir(String label) async {
  final temp = await getTemporaryDirectory();
  final dir = Directory(
    '${temp.path}/ui_test_${label}_${DateTime.now().millisecondsSinceEpoch}',
  );
  await dir.create(recursive: true);
  return dir.path;
}

EngineRepository _testRepo(WidgetTester tester) {
  return ProviderScope.containerOf(
    tester.element(find.byType(MaterialApp)),
  ).read(engineRepositoryProvider);
}

Future<void> _startFixtureServer() async {
  if (_fixtureServer != null) {
    return;
  }
  final bytes = playableMp4Bytes();
  _fixtureServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final fixtureMp4Url = 'http://127.0.0.1:${_fixtureServer!.port}/clip.mp4';

  _fixtureServer!.listen((request) async {
    final path = request.uri.path;
    if (path == '/series.html') {
      request.response.headers.contentType = ContentType.html;
      request.response.write(
        '<title>Series</title><a href="/one.mp4">第1集</a><a href="/two.mp4">第2集</a>',
      );
      await request.response.close();
      return;
    }
    if (const [
      '/master.m3u8',
      '/720p.m3u8',
      '/1080p.m3u8',
      '/segments/seg0.ts',
    ].contains(path)) {
      Directory dir = File(Platform.resolvedExecutable).parent;
      while (!Directory('${dir.path}/engine/tests/fixtures/hls').existsSync() &&
          dir.parent.path != dir.path) {
        dir = dir.parent;
      }
      final file = File('${dir.path}/engine/tests/fixtures/hls$path');
      request.response.headers.contentType = path.endsWith('.ts')
          ? ContentType('video', 'mp2t')
          : ContentType('application', 'vnd.apple.mpegurl');
      request.response.add(await file.readAsBytes());
      await request.response.close();
      return;
    }
    if (!const ['/clip.mp4', '/one.mp4', '/two.mp4'].contains(path)) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    request.response.headers.set('accept-ranges', 'bytes');
    request.response.headers.contentType = ContentType('video', 'mp4');
    request.response.headers.contentLength = bytes.length;

    if (request.method == 'HEAD') {
      request.response.statusCode = HttpStatus.ok;
      await request.response.close();
      return;
    }

    if (request.method == 'GET') {
      final range = request.headers.value(HttpHeaders.rangeHeader);
      if (range != null && range.startsWith('bytes=')) {
        final spec = range.substring(6);
        final parts = spec.split('-');
        final start = int.parse(parts[0]);
        final end = parts.length > 1 && parts[1].isNotEmpty
            ? int.parse(parts[1])
            : bytes.length - 1;
        final chunk = bytes.sublist(start, end + 1);
        request.response.statusCode = HttpStatus.partialContent;
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/${bytes.length}',
        );
        request.response.contentLength = chunk.length;
        request.response.add(chunk);
        await request.response.close();
        return;
      }

      request.response.statusCode = HttpStatus.ok;
      request.response.add(bytes);
      await request.response.close();
      return;
    }

    request.response.statusCode = HttpStatus.methodNotAllowed;
    await request.response.close();
  });

  _fixtureMp4Url = fixtureMp4Url;
}

late String _fixtureMp4Url;

Future<void> _stopFixtureServer() async {
  await _fixtureServer?.close(force: true);
  _fixtureServer = null;
}

Future<void> _pumpUntilCondition(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 15),
}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    if (condition()) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 1));
  }
  fail('Timed out after ${timeout.inSeconds}s waiting for condition');
}

Future<void> _waitForLibraryItemInEngine(
  WidgetTester tester,
  String title,
) async {
  final end = DateTime.now().add(const Duration(seconds: 60));
  while (DateTime.now().isBefore(end)) {
    if (_testRepo(tester).listLibrary().any((item) => item.title == title)) {
      return;
    }
    await pumpEngineEvents(tester);
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  fail('Timed out waiting for library item: $title');
}

Future<void> _openLibraryDetailForTitle(
  WidgetTester tester,
  String title,
) async {
  final repo = _testRepo(tester);
  final items = repo
      .listLibrary()
      .where((item) => item.title == title)
      .toList();
  expect(items, hasLength(1));
  final itemId = items.first.id;

  final container = ProviderScope.containerOf(tester.element(find.text('片库')));
  container.read(appRouterProvider).push('/library/$itemId');
  await _pumpUntilCondition(
    tester,
    () => find.text('播放').evaluate().isNotEmpty,
  );
}

Future<void> _launchApp(
  WidgetTester tester, {
  required String testLabel,
  bool reopen = false,
}) async {
  if (!reopen) _activeDataDir = await _createIsolatedDataDir(testLabel);
  openNativeLibrary();

  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        engineHostProvider.overrideWith((ref) async {
          final host = await EngineHost.open(_activeDataDir!);
          ref.onDispose(host.dispose);
          return host;
        }),
      ],
      child: const VideoSniffingApp(),
    ),
  );
  await _pumpUntilCondition(
    tester,
    () =>
        find.text('正在初始化引擎…').evaluate().isEmpty &&
        find.text('片库').evaluate().isNotEmpty,
  );
}

Future<void> _tapFilledButton(WidgetTester tester, String label) async {
  final finder = find.ancestor(
    of: find.text(label),
    matching: find.byType(FilledButton),
  );
  final button = tester.widget<FilledButton>(finder);
  final onPressed = button.onPressed;
  expect(onPressed, isNotNull);
  onPressed!();
  await tester.pump();
}

Future<void> _tapDownload(WidgetTester tester) async {
  final finder = find.ancestor(
    of: find.text('下载'),
    matching: find.byType(FilledButton),
  );
  final button = tester.widget<FilledButton>(finder);
  final onPressed = button.onPressed;
  expect(onPressed, isNotNull);
  await tester.runAsync(() async {
    await (onPressed! as Future<void> Function())();
  });
  await _pumpUntilCondition(
    tester,
    () => find.byKey(const Key('tasks_list')).evaluate().isNotEmpty,
    timeout: const Duration(seconds: 10),
  );
}

Future<void> _enqueueFixtureMp4(
  WidgetTester tester, {
  required String title,
}) async {
  final addTab = find.text('添加');
  await tester.ensureVisible(addTab);
  await tester.tap(addTab);
  await _pumpUntilCondition(
    tester,
    () => find.byKey(const Key('add_url_field')).evaluate().isNotEmpty,
  );
  await tester.enterText(
    find.byKey(const Key('add_url_field')),
    _fixtureMp4Url,
  );
  await tester.tap(find.byKey(const Key('add_resolve_button')));
  await pumpEngineEvents(tester);
  await _pumpUntilCondition(
    tester,
    () => find.byKey(const Key('resolve_title_field')).evaluate().isNotEmpty,
  );

  await tester.enterText(find.byKey(const Key('resolve_title_field')), title);
  await _tapDownload(tester);
  await _pumpUntilCondition(
    tester,
    () => find.text(title).evaluate().isNotEmpty,
  );
}

Future<void> _waitForTaskCompleted(
  WidgetTester tester, {
  required String title,
}) async {
  final end = DateTime.now().add(const Duration(seconds: 60));
  while (DateTime.now().isBefore(end)) {
    for (final task in _testRepo(tester).listTasks()) {
      if (task.title != title) {
        continue;
      }
      if (task.status == TaskStatus.completed) {
        await pumpEngineEvents(tester);
        await _waitForLibraryItemInEngine(tester, title);
        await pumpEngineEvents(tester);
        return;
      }
      if (task.status == TaskStatus.failed) {
        fail('Download failed: ${task.errorMessage ?? "unknown error"}');
      }
    }

    final tasksTab = find.text('任务');
    await tester.ensureVisible(tasksTab);
    await tester.tap(tasksTab);
    await pumpEngineEvents(tester);
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  fail('Timed out waiting for task to complete');
}

void _ensureMediaKit() {
  MediaKit.ensureInitialized();
}

Future<Player> _waitForPlayer(WidgetTester tester) async {
  // The loading scaffold already has a back button before Video is mounted.
  final video = find.byType(Video);
  await _pumpUntilCondition(tester, () {
    if (find.text('找不到分集').evaluate().isNotEmpty) {
      fail('Player could not find the requested episode');
    }
    return video.evaluate().isNotEmpty;
  });
  return tester.widget<Video>(video).controller.player;
}

Future<void> _runPlayerResumeFlow(WidgetTester tester, String title) async {
  _ensureMediaKit();
  await _openLibraryDetailForTitle(tester, title);
  await _tapFilledButton(tester, '播放');
  final player = await _waitForPlayer(tester);
  await _pumpUntilCondition(
    tester,
    () => player.state.position.inMilliseconds >= 1200,
  );
  await player.pause();
  await pumpEngineEvents(tester);
  final backButton = tester.widget<IconButton>(
    find.byKey(const Key('player_back')),
  );
  expect(backButton.onPressed, isNotNull);
  backButton.onPressed!();
  await _pumpUntilCondition(
    tester,
    () => find.text('播放').evaluate().isNotEmpty,
    timeout: const Duration(seconds: 5),
  );

  final savedMs = await _verifyReopenedProgress(tester, title);
  await tester.tap(find.text('继续播放'));
  final resumed = await _waitForPlayer(tester);
  await _pumpUntilCondition(
    tester,
    () => resumed.state.position.inMilliseconds > 0,
  );
  expect(resumed.state.position.inMilliseconds, closeTo(savedMs, 500));
  tester.widget<IconButton>(find.byKey(const Key('player_back'))).onPressed!();
  await _pumpUntilCondition(
    tester,
    () => find.byType(Video).evaluate().isEmpty,
  );
}

Future<int> _verifyReopenedProgress(WidgetTester tester, String title) async {
  final repo = _testRepo(tester);
  final items = repo
      .listLibrary()
      .where((item) => item.title == title)
      .toList();
  expect(items, hasLength(1));
  final episodes = repo.listEpisodes(items.first.id);
  expect(episodes, hasLength(1));
  expect(episodes.first.positionMs, greaterThan(0));
  expect(episodes.first.durationMs, greaterThan(0));
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
  await _launchApp(tester, testLabel: 'u1-u3-flow', reopen: true);
  await _pumpUntilCondition(
    tester,
    () => find.text('继续播放').evaluate().isNotEmpty,
  );
  final reopened = _testRepo(tester);
  final restored = reopened.listEpisodes(items.first.id).single;
  expect(restored.positionMs, episodes.first.positionMs);
  expect(restored.positionMs, greaterThanOrEqualTo(1200));
  expect(restored.positionMs, lessThan(restored.durationMs!));
  expect(restored.durationMs, episodes.first.durationMs);
  return restored.positionMs;
}

typedef LibraryReadyCallback =
    Future<void> Function(WidgetTester tester, String mediaPath);

Future<void> runAppUiSmokeFlow(
  WidgetTester tester, {
  bool stopBeforePlay = false,
  bool headless = false,
  LibraryReadyCallback? onLibraryReady,
}) async {
  await _startFixtureServer();
  try {
    final title = 'ui-smoke-${DateTime.now().millisecondsSinceEpoch}';

    await _launchApp(tester, testLabel: 'u1-u3-flow');
    await _enqueueFixtureMp4(tester, title: title);
    expect(find.text(title), findsWidgets);

    await _waitForTaskCompleted(tester, title: title);
    await tester.tap(find.text('片库'));
    await pumpEngineEvents(tester);
    await _pumpUntilCondition(
      tester,
      () =>
          find.byKey(const Key('library_list')).evaluate().isNotEmpty ||
          find.textContaining(title).evaluate().isNotEmpty,
      timeout: const Duration(seconds: 30),
    );
    expect(find.textContaining(title), findsWidgets);

    final repo = _testRepo(tester);
    final items = repo
        .listLibrary()
        .where((item) => item.title == title)
        .toList();
    expect(items, hasLength(1));
    final episodes = repo.listEpisodes(items.first.id);
    expect(episodes, isNotEmpty);
    final mediaPath = episodes.first.filePath;

    if (onLibraryReady != null) {
      await onLibraryReady(tester, mediaPath);
      return;
    }

    if (stopBeforePlay || headless) {
      await _openLibraryDetailForTitle(tester, title);
      if (headless) {
        final scope = ProviderScope.containerOf(
          tester.element(find.byType(MaterialApp)),
        );
        final host = await scope.read(engineHostProvider.future);
        host.recordPlayback(episodes.single.id, 1200, 3000);
        expect(await _verifyReopenedProgress(tester, title), 1200);
      }
      return;
    }

    await _runPlayerResumeFlow(tester, title);
  } finally {
    await _stopFixtureServer();
  }
}

Future<void> runQualityAndSeries(WidgetTester t) async {
  _ensureMediaKit();
  const token = String.fromEnvironment('CINEMA_RESTART_ID');
  const phase = String.fromEnvironment('CINEMA_PHASE');
  File? checkpoint;
  if (token.isNotEmpty) {
    expect(token, matches(RegExp(r'^[a-f0-9]{32}$')));
    final dir = Directory(
      '${(await getTemporaryDirectory()).path}/sniff-series-$token',
    );
    checkpoint = File('${dir.path}/checkpoint.json');
    _activeDataDir = dir.path;
    if (phase == 'reopen') {
      final original = jsonDecode(await checkpoint.readAsString());
      expect(original['pid'], isNot(pid));
      await _launchApp(t, testLabel: 'series', reopen: true);
      final repo = _testRepo(t);
      final item = repo.listLibrary().singleWhere((v) => v.title == 'Series');
      final ep = repo.listEpisodes(item.id).singleWhere((v) => v.index == 2);
      expect(ep.id, original['id']);
      expect(ep.durationMs, original['duration']);
      expect(ep.positionMs, original['at']);
      expect(await File(ep.filePath).exists(), isTrue);
      await _pumpUntilCondition(
        t,
        () => find.text('继续播放').hitTestable().evaluate().isNotEmpty,
      );
      await t.tap(find.text('继续播放'));
      await _pumpUntilCondition(
        t,
        () => find.text('Series · 第 2 集').evaluate().isNotEmpty,
      );
      final p = await _waitForPlayer(t);
      await _pumpUntilCondition(t, () => p.state.position.inMilliseconds > 0);
      final actual = p.state.position.inMilliseconds;
      expect(actual, closeTo(ep.positionMs, 500));
      debugPrint(
        'Restart verified pid=$pid saved=${ep.positionMs} resumed=$actual duration=${ep.durationMs}',
      );
      await t.binding.handlePopRoute();
      await _pumpUntilCondition(t, () => find.byType(Video).evaluate().isEmpty);
      return;
    }
    expect(phase, 'write');
    expect(await dir.exists(), isFalse);
    await dir.create();
  }
  await _startFixtureServer();
  try {
    await _launchApp(t, testLabel: 'series', reopen: checkpoint != null);
    Future<void> resolve(String file) async {
      await _pumpUntilCondition(
        t,
        () => find.text('添加').hitTestable().evaluate().isNotEmpty,
      );
      await t.tap(find.text('添加'));
      await _pumpUntilCondition(
        t,
        () => find.byKey(const Key('add_url_field')).evaluate().isNotEmpty,
      );
      await t.enterText(
        find.byKey(const Key('add_url_field')),
        _fixtureMp4Url.replaceFirst('clip.mp4', file),
      );
      await t.tap(find.byKey(const Key('add_resolve_button')));
      await pumpEngineEvents(t);
      await _pumpUntilCondition(
        t,
        () => find.text('确认下载').evaluate().isNotEmpty,
      );
    }

    await resolve('master.m3u8');
    await t.tap(find.text('720p'));
    await t.pump();
    await t.enterText(find.byKey(const Key('resolve_title_field')), 'HLS');
    await _tapDownload(t);
    await _waitForTaskCompleted(t, title: 'HLS');
    final task = _testRepo(t).listTasks().single;
    expect(task.sourceUrl, endsWith('/720p.m3u8'));
    expect(task.qualityLabel, '720p');
    await resolve('series.html');
    await t.tap(find.text('取消全选'));
    await t.pump();
    expect(find.text('0/2'), findsOneWidget);
    await t.tap(find.text('全选'));
    await t.enterText(find.byKey(const Key('resolve_series_title')), 'Series');
    await t.pump();
    await _tapDownload(t);
    final repo = _testRepo(t);
    await _pumpUntilCondition(t, () {
      final item = repo
          .listLibrary()
          .where((a) => a.title == 'Series')
          .firstOrNull;
      return item != null && repo.listEpisodes(item.id).length == 2;
    }, timeout: const Duration(seconds: 45));
    await _pumpUntilCondition(
      t,
      () => find.text('片库').hitTestable().evaluate().isNotEmpty,
    );
    await t.tap(find.text('片库').hitTestable());
    await _pumpUntilCondition(
      t,
      () =>
          find.text('我的片库').evaluate().isNotEmpty &&
          find.text('Series').hitTestable().evaluate().isNotEmpty,
    );
    await t.tap(find.text('Series').hitTestable().first);
    await _pumpUntilCondition(
      t,
      () => find.text('播放第 1 集').hitTestable().evaluate().isNotEmpty,
    );
    await t.tap(find.text('播放第 1 集'));
    await _pumpUntilCondition(
      t,
      () => find.byTooltip('选集').hitTestable().evaluate().isNotEmpty,
    );
    final p = await _waitForPlayer(t);
    await t.tap(find.byTooltip('选集'));
    await _pumpUntilCondition(
      t,
      () => find.text('第 2 集').hitTestable().evaluate().isNotEmpty,
    );
    await t.tap(find.text('第 2 集').last);
    await _pumpUntilCondition(
      t,
      () => find.text('Series · 第 2 集').evaluate().isNotEmpty,
    );
    expect(await _waitForPlayer(t), same(p));
    await _pumpUntilCondition(t, () => p.state.position.inMilliseconds >= 1200);
    await p.pause();
    await t.binding.handlePopRoute();
    await _pumpUntilCondition(t, () => find.byType(Video).evaluate().isEmpty);
    final item = repo.listLibrary().singleWhere((v) => v.title == 'Series');
    final ep = repo.listEpisodes(item.id).singleWhere((v) => v.index == 2);
    expect(ep.positionMs, greaterThanOrEqualTo(1200));
    expect(ep.positionMs, lessThan(ep.durationMs!));
    if (checkpoint != null) {
      await checkpoint.writeAsString(
        jsonEncode({
          'pid': pid,
          'at': ep.positionMs,
          'duration': ep.durationMs,
          'id': ep.id,
        }),
        flush: true,
      );
      debugPrint(
        'Checkpoint pid=$pid saved=${ep.positionMs} duration=${ep.durationMs}',
      );
    }
  } finally {
    await _stopFixtureServer();
  }
}
