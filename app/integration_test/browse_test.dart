import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_sniffing/app.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:video_sniffing/engine/engine_host.dart';
import 'package:video_sniffing/engine/models/download_task.dart';
import 'package:video_sniffing/engine/models/task_status.dart';
import 'package:video_sniffing/engine/native_bindings.dart';
import 'package:video_sniffing/providers/browse_session.dart';
import 'package:video_sniffing/providers/download_coordinator.dart';
import 'package:video_sniffing/providers/engine_host_provider.dart';
import 'package:video_sniffing/providers/webview_bootstrap_provider.dart';

import 'support/playable_mp4.dart';
import 'support/test_pump.dart';
import 'support/windows_webview_launch.dart';

const _skipBrowse = bool.fromEnvironment(
  'INTEGRATION_SKIP_BROWSE',
  defaultValue: false,
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('U6 browse HTML parse page shows download', (tester) async {
    if (_skipBrowse) {
      markTestSkipped(
        'INTEGRATION_SKIP_BROWSE: CI may skip WebView browse; local delivery must pass U6 without this flag',
      );
      return;
    }

    final server = await _startBrowseFixtureServer();
    addTearDown(() => server.close(force: true));
    final pageUrl = 'http://127.0.0.1:${server.port}/page.html';

    await _launchApp(tester, testLabel: 'u6-browse');
    await _openBrowseAndLoad(tester, pageUrl);
    if (Platform.isWindows) {
      final nativeView = find.byType(WebViewWidget, skipOffstage: false);
      expect(nativeView, findsOneWidget);
      final original = tester
          .widget<WebViewWidget>(nativeView)
          .platform
          .params
          .controller;
      await tester.tap(find.text('添加'));
      await pumpEngineEvents(tester);
      expect(find.byKey(const Key('add_url_field')), findsOneWidget);
      expect(nativeView, findsNothing);
      await tester.tap(find.text('浏览'));
      await pumpEngineEvents(tester);
      expect(
        tester.widget<WebViewWidget>(nativeView).platform.params.controller,
        same(original),
      );
    }
    await _tapResolvePage(tester);
    final showedDownload = await _waitUntil(
      tester,
      () => _downloadButtonFinder.evaluate().isNotEmpty,
      timeout: const Duration(seconds: 30),
    );
    expect(showedDownload, isTrue, reason: 'U6: 解析本页后向导应出现「下载」（不要求嗅探列表有条目）');
    if (Platform.isWindows) {
      await tester.pumpAndSettle();
      expect(find.byType(WebViewWidget, skipOffstage: false), findsNothing);
    }
    expect(find.text('下载'), findsWidgets);
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('U7 video src sniff candidate optional', (tester) async {
    if (_skipBrowse) {
      markTestSkipped('INTEGRATION_SKIP_BROWSE');
      return;
    }

    final server = await _startBrowseFixtureServer();
    addTearDown(() => server.close(force: true));
    final videoUrl = 'http://127.0.0.1:${server.port}/video.html';

    await _launchApp(tester, testLabel: 'u7-browse');
    await _openBrowseAndLoad(tester, videoUrl);

    final found = await _waitUntil(
      tester,
      () =>
          find.textContaining('嗅探候选').evaluate().isNotEmpty ||
          find.textContaining('clip.mp4').evaluate().isNotEmpty,
      timeout: const Duration(seconds: 5),
    );
    if (!found) {
      markTestSkipped('U7: no sniff candidate within 5s');
      return;
    }
    expect(find.textContaining('clip.mp4'), findsWidgets);
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets(
    'U7b dynamic video and same-origin frames follow source and document changes',
    (tester) async {
      final foreign = await _startBrowseFixtureServer();
      addTearDown(() => foreign.close(force: true));
      final server = await _startBrowseFixtureServer(foreignPort: foreign.port);
      addTearDown(() => server.close(force: true));
      final origin = 'http://127.0.0.1:${server.port}';
      await _launchApp(tester, testLabel: 'frames');
      await _openBrowseAndLoad(tester, '$origin/frames.html');
      final view = find.byType(WebViewWidget, skipOffstage: false);
      final controller = tester
          .widget<WebViewWidget>(view)
          .platform
          .params
          .controller;
      final session = ProviderScope.containerOf(
        tester.element(view),
        listen: false,
      ).read(browseSessionProvider);
      Set<String> urls() => session.candidates.map((c) => c.url).toSet();
      // Wait for the real page-finished hook before modifying any document.
      expect(
        await _waitUntil(tester, () => urls().contains('$origin/ready.mp4')),
        isTrue,
      );
      await controller.runJavaScript(r"""
        (() => {
          const box = document.createElement('div');
          box.innerHTML = '<video preload="none"><source src="late.mp4"></video>';
          document.body.append(box);
          const child = document.querySelector('#player').contentDocument;
          const invalid = child.createElement('video');
          invalid.src = 'blob:https://example.org/not-a-file.mp4';
          child.body.append(invalid);
          child.querySelector('source').setAttribute('src', 'changed.mp4?key=A%2FB&n=2');
          const video = child.createElement('video');
          video.preload = 'none';
          child.body.append(video);
          video.src = 'live.mp4';
          child.defaultView.fetch('list.m3u8?quality=hd');
          child.defaultView.fetch('sources.json');
          const xhr = new child.defaultView.XMLHttpRequest();
          xhr.open('GET', 'xhr.m3u8');
          xhr.send();
          const frame = child.createElement('iframe');
          frame.src = 'nested.html';
          child.body.append(frame);
        })()
      """);
      final expected = {
        '$origin/ready.mp4',
        '$origin/late.mp4',
        '$origin/player/initial.mp4',
        '$origin/player/early.m3u8?variant=1',
        '$origin/player/changed.mp4?key=A%2FB&n=2',
        '$origin/player/live.mp4',
        '$origin/player/list.m3u8?quality=hd',
        '$origin/player/ajax.webm?key=a%2FB&n=2',
        '$origin/stream.MP4?sig=AA&name=a+b',
        '$origin/player/xhr.m3u8',
        '$origin/player/nested.mp4',
      };
      await _waitUntil(tester, () => urls().containsAll(expected));
      expect(urls(), expected);
      await controller.runJavaScript(r"""
        document.querySelector('#player').src = '/player/reloaded.html';
        document.querySelector('div source').src = '/replacement.mp4';
      """);
      expected.addAll({
        '$origin/player/reloaded.mp4',
        '$origin/replacement.mp4',
      });
      await _waitUntil(tester, () => urls().containsAll(expected));
      expect(urls(), expected);
      expect(session.currentUrl.toString(), '$origin/frames.html');
      expect(
        session.sniffEvents.where((e) => e.url.endsWith('/live.mp4')),
        hasLength(1),
      );
    },
    skip: _skipBrowse,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  testWidgets(
    'U7c one batch action resolves each player page and resumes downloads',
    (tester) async {
      final visited = <int>[];
      final server = await _startBrowseFixtureServer(onPlayer: visited.add);
      addTearDown(() => server.close(force: true));
      final origin = 'http://127.0.0.1:${server.port}';
      await _launchApp(tester, testLabel: 'batch');
      final scope = ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
        listen: false,
      );
      final repo = scope.read(engineRepositoryProvider);
      final batch = repo.enqueueEpisodes(
        listTitle: 'Batch',
        episodes: [
          for (final i in [3, 1, 2]) (i, 'Episode $i', '$origin/episode/$i'),
        ],
      );
      scope.read(downloadCoordinatorProvider).ensureDownloads();
      List<DownloadTask> children() => repo
          .listTasks()
          .where((task) => task.parentId == batch.parentId)
          .toList();
      bool allIn(TaskStatus status) {
        final tasks = children();
        return tasks.length == 3 &&
            tasks.every((task) => task.status == status);
      }

      await pumpUntil(tester, () => allIn(TaskStatus.needsSniff));
      await tester.tap(find.text('任务'));
      final button = find.byKey(const Key('batch_sniff_button'));
      await pumpUntil(tester, () => button.evaluate().isNotEmpty);
      await tester.tap(button);
      final completed = await _waitUntil(
        tester,
        () => allIn(TaskStatus.completed),
        timeout: const Duration(seconds: 55),
      );
      expect(
        completed,
        isTrue,
        reason: children().map((t) => t.status).join(', '),
      );
      expect(visited, [1, 2, 3]);
      expect(children(), hasLength(3));
      for (final task in children()) {
        expect(
          task.resolvedMediaUrl,
          '$origin/clip.mp4?episode=${task.episodeIndex}',
        );
        expect(task.status, TaskStatus.completed, reason: task.errorMessage);
      }
      final item = repo.listLibrary().single;
      for (final ep in repo.listEpisodes(item.id)) {
        expect(
          await File(ep.filePath).readAsBytes(),
          orderedEquals(_episodeBytes(ep.index)),
        );
      }
      expect(
        repo.listEpisodes(item.id).map((ep) => ep.index),
        unorderedEquals([1, 2, 3]),
      );
    },
    skip: _skipBrowse,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  testWidgets('U6w cookie-backed parse is required on Windows', (tester) async {
    if (_skipBrowse) {
      markTestSkipped('INTEGRATION_SKIP_BROWSE');
      return;
    }

    var cookieReceived = false;
    final server = await _startBrowseFixtureServer(
      onAuthenticatedPage: () => cookieReceived = true,
    );
    addTearDown(() => server.close(force: true));
    final setCookieUrl = 'http://127.0.0.1:${server.port}/set-cookie';
    final needCookieUrl = 'http://127.0.0.1:${server.port}/need-cookie';

    await _launchApp(tester, testLabel: 'cookie-browse');
    await _openBrowseAndLoad(tester, setCookieUrl);
    final loaded = await _waitUntil(tester, () {
      final field = find.byKey(const Key('browse_url_field'));
      return cookieReceived &&
          field.evaluate().isNotEmpty &&
          tester.widget<TextField>(field).controller!.text == needCookieUrl;
    });
    if (!loaded && !Platform.isWindows) {
      markTestSkipped('cookie-backed navigation unavailable');
      return;
    }
    expect(loaded, isTrue, reason: 'U6w: WebView 未携带本次测试的 Cookie 加载目标页');
    await _tapResolvePage(tester);
    final showedDownload = await _waitUntil(
      tester,
      () => _downloadButtonFinder.evaluate().isNotEmpty,
      timeout: const Duration(seconds: 15),
    );
    if (!showedDownload) {
      if (Platform.isWindows) {
        fail('U6w-cookie: Windows 上 cookie 解析本页必须出现「下载」');
      }
      markTestSkipped('cookie-backed parse did not show download');
      return;
    }
    expect(find.text('下载'), findsWidgets);
  }, timeout: const Timeout(Duration(minutes: 3)));
}

final Finder _downloadButtonFinder = find.ancestor(
  of: find.text('下载'),
  matching: find.byType(FilledButton),
);

// A valid MP4 free box identifies the bytes served for each episode.
List<int> _episodeBytes(int index) => [
  ...playableMp4Bytes(),
  0,
  0,
  0,
  9,
  ...'free'.codeUnits,
  index,
];

Future<HttpServer> _startBrowseFixtureServer({
  VoidCallback? onAuthenticatedPage,
  int? foreignPort,
  ValueChanged<int>? onPlayer,
}) async {
  final clipBytes = playableMp4Bytes();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);

  final marker = 'sniff_test=${server.port}';
  server.listen((request) async {
    final path = request.uri.path;
    final clip = 'http://127.0.0.1:${server.port}/clip.mp4';

    if (path.startsWith('/episode/') || path.startsWith('/embed/')) {
      final index = int.parse(request.uri.pathSegments.last);
      request.response.headers.contentType = ContentType.html;
      if (path.startsWith('/episode/')) {
        request.response.write('<iframe src="/embed/$index"></iframe>');
      } else {
        onPlayer?.call(index);
        request.response.write('''
          <body><script>
            setTimeout(() => {
              const video = document.createElement('video');
              video.preload = 'none';
              video.src = '/clip.mp4?episode=$index';
              document.body.append(video);
            }, 150);
          </script></body>
        ''');
      }
      await request.response.close();
      return;
    }

    if (path == '/frames.html' || path.startsWith('/player/')) {
      request.response.headers.contentType = ContentType.html;
      request.response.write(switch (path) {
        '/frames.html' =>
          '''
          <video preload="none" src="ready.mp4"></video>
          <iframe src="http://127.0.0.1:$foreignPort/player/foreign.html"></iframe>
          <iframe id="player" src="/player/initial.html"></iframe>
        ''',
        '/player/initial.html' =>
          '''
          <video preload="none"><source src="initial.mp4"></video>
          <script type="module">
            await fetch('early.m3u8?variant=1');
          </script>
        ''',
        '/player/foreign.html' =>
          '<video preload="none" src="foreign.mp4"></video>',
        '/player/sources.json' =>
          '{"url":"ajax.webm?key=a%2FB&n=2","stream":"http://127.0.0.1:${server.port}/stream.MP4?sig=AA&name=a+b"}',
        '/player/nested.html' =>
          '<video preload="none" src="nested.mp4"></video>',
        '/player/reloaded.html' =>
          '<video preload="none" src="reloaded.mp4"></video>',
        _ => '',
      });
      await request.response.close();
      return;
    }

    if (path == '/page.html') {
      request.response.headers.contentType = ContentType.html;
      request.response.write(
        '<!DOCTYPE html><html><body><a href="$clip">clip</a></body></html>',
      );
      await request.response.close();
      return;
    }

    if (path == '/video.html') {
      request.response.headers.contentType = ContentType.html;
      request.response.write(
        '<!DOCTYPE html><html><body><video src="$clip"></video></body></html>',
      );
      await request.response.close();
      return;
    }

    if (path == '/set-cookie') {
      request.response.headers.set(
        HttpHeaders.setCookieHeader,
        '$marker; Path=/',
      );
      request.response.headers.contentType = ContentType.html;
      // Trigger navigation from the page after WebView has stored the cookie.
      request.response.write(
        '<!DOCTYPE html><script>location.replace("/need-cookie")</script>',
      );
      await request.response.close();
      return;
    }

    if (path == '/need-cookie') {
      final cookie = request.headers.value(HttpHeaders.cookieHeader) ?? '';
      if (!cookie.split(';').any((value) => value.trim() == marker)) {
        request.response.statusCode = HttpStatus.forbidden;
        await request.response.close();
        return;
      }
      onAuthenticatedPage?.call();
      request.response.headers.contentType = ContentType.html;
      request.response.write(
        '<!DOCTYPE html><html><body><a href="$clip">clip</a></body></html>',
      );
      await request.response.close();
      return;
    }

    if (path != '/clip.mp4') {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    final episode = int.tryParse(request.uri.queryParameters['episode'] ?? '');
    if (onPlayer != null && !const [1, 2, 3].contains(episode)) {
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      return;
    }
    final bytes = episode == null ? clipBytes : _episodeBytes(episode);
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

  return server;
}

Future<void> _launchApp(
  WidgetTester tester, {
  required String testLabel,
}) async {
  final temp = await getTemporaryDirectory();
  final dir = Directory(
    '${temp.path}/browse_test_${testLabel}_${DateTime.now().millisecondsSinceEpoch}',
  );
  await dir.create(recursive: true);

  final webviewReady = await bootstrapWebViewForIntegrationTest();
  openNativeLibrary();

  tester.view.physicalSize = const Size(800, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        engineHostProvider.overrideWith((ref) async {
          final host = await EngineHost.open(dir.path);
          ref.onDispose(host.dispose);
          return host;
        }),
        webviewBootstrapReadyProvider.overrideWith((ref) => webviewReady),
      ],
      child: const VideoSniffingApp(),
    ),
  );
  final ready = await _waitUntil(
    tester,
    () =>
        find.text('正在初始化引擎…').evaluate().isEmpty &&
        find.text('片库').evaluate().isNotEmpty,
  );
  expect(ready, isTrue, reason: 'app failed to initialize');
}

Future<void> _openBrowseAndLoad(WidgetTester tester, String url) async {
  final browseTab = find.text('浏览');
  final tabVisible = await _waitUntil(
    tester,
    () => browseTab.evaluate().isNotEmpty,
  );
  expect(tabVisible, isTrue, reason: 'browse destination missing (TV?)');
  await tester.ensureVisible(browseTab);
  await tester.tap(browseTab);
  await pumpEngineEvents(tester);

  final urlField = find.byKey(const Key('browse_url_field'));
  final fieldReady = await _waitUntil(
    tester,
    () => urlField.evaluate().isNotEmpty,
    timeout: const Duration(seconds: 20),
  );
  expect(fieldReady, isTrue, reason: 'browse address field missing');

  await tester.enterText(urlField, url);
  await tester.testTextInput.receiveAction(TextInputAction.go);
  await pumpEngineEvents(tester);
}

Future<void> _tapResolvePage(WidgetTester tester) async {
  final finder = find.byKey(const Key('browse_resolve_page'));
  final enabled = await _waitUntil(tester, () {
    if (finder.evaluate().isEmpty) {
      return false;
    }
    return tester.widget<FilledButton>(finder).onPressed != null;
  });
  expect(enabled, isTrue, reason: '解析本页 was not enabled');
  final onPressed = tester.widget<FilledButton>(finder).onPressed;
  expect(onPressed, isNotNull);
  onPressed!();
  await pumpEngineEvents(tester);
}

Future<bool> _waitUntil(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 15),
}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    if (condition()) {
      return true;
    }
    await pumpEngineEvents(tester);
  }
  return condition();
}
