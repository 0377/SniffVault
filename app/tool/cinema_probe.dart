import 'package:video_sniffing/bootstrap/windows_webview_bootstrap.dart';
import 'package:video_sniffing/engine/engine_host.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:video_sniffing/providers/library_provider.dart';
import 'package:video_sniffing/providers/tasks_provider.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:convert';
import 'dart:developer' as dev;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_sniffing/engine/models/library_item.dart';
import 'package:video_sniffing/engine/models/library_item_kind.dart';
import 'package:video_sniffing/engine/models/library_episode.dart';
import 'package:video_sniffing/engine/models/download_task.dart';
import 'package:video_sniffing/engine/models/task_status.dart';
import 'package:video_sniffing/providers/engine_host_provider.dart';
import 'package:video_sniffing/providers/device_profile.dart';
import 'package:video_sniffing/router.dart';
import 'package:video_sniffing/ui/app_theme.dart';
import '../test/fakes/fake_engine_repository.dart';
import '../test/fakes/fake_ready_engine_host.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final out = Directory(Platform.environment['PROBE_OUT']!)
    ..createSync(recursive: true);
  final log = File('${out.path}/probe.log');
  ui.PlatformDispatcher.instance.onError = (error, stack) {
    log.writeAsStringSync('$error\n$stack\n', mode: FileMode.append);
    return true;
  };
  FlutterError.onError = (e) =>
      log.writeAsStringSync('$e\n', mode: FileMode.append);
  log.writeAsStringSync('${(await dev.Service.getInfo()).serverUri}\n');
  final video = Platform.environment['PROBE_VIDEO'];
  final extended = Platform.environment['PROBE_LONG_VIDEO'];
  final atlas = Platform.environment['PROBE_ART'];
  final covers = <String>[];
  if (atlas != null) {
    final codec = await ui.instantiateImageCodec(
      await File(atlas).readAsBytes(),
    );
    final src = (await codec.getNextFrame()).image;
    final w = src.width.toDouble(), h = src.height.toDouble();
    for (int i = 0; i < 7; i++) {
      final r = i == 6
          ? Rect.fromLTWH(0, 0, w, h * .465)
          : Rect.fromLTWH(i * w / 6 + 2, h * .5, w / 6 - 4, h * .495);
      final rec = ui.PictureRecorder();
      Canvas(rec).drawImageRect(src, r, Offset.zero & r.size, Paint());
      final pic = rec.endRecording();
      final im = await pic.toImage(r.width.floor(), r.height.floor());
      final file = File('${out.path}/cover$i.png');
      await file.writeAsBytes(
        (await im.toByteData(
          format: ui.ImageByteFormat.png,
        ))!.buffer.asUint8List(),
      );
      covers.add(file.path);
      im.dispose();
      pic.dispose();
    }
    src.dispose();
    codec.dispose();
  }
  const titles = ['雨夜来电', '雪线', '落日飞驰', '林间万物', '长夏未央', '深蓝之下', '北境来信'];
  final repo = FakeEngineRepository();
  repo.libraryItems = List.generate(1008, (i) {
    final series = [1, 3, 4, 6].contains(i);
    final item = LibraryItem(
      id: 'i$i',
      kind: series ? LibraryItemKind.series : LibraryItemKind.single,
      title: i < 7 ? titles[i] : '影片 $i',
      createdAtMs: 2000 - i,
      season: series ? (i == 3 ? 2 : 1) : null,
      posterPath: covers.isEmpty ? null : covers[i < 7 ? i : i % 6],
    );
    repo.episodesByItemId[item.id] = List.generate(
      series
          ? (i == 3
                ? 8
                : i == 4
                ? 12
                : 6)
          : 1,
      (j) => LibraryEpisode(
        id: 'e$i-$j',
        itemId: item.id,
        index: j + 1,
        title: '第${j + 1}集',
        filePath: extended ?? video ?? Platform.resolvedExecutable,
        durationMs:
            1000 *
            (series
                ? [2702, 2856, 2892, 2788, 2941, 3100][j % 6]
                : i == 0
                ? 6480
                : i == 2
                ? 7560
                : 5520),
        positionMs: i == 6
            ? (j < 2
                  ? 3000000
                  : j == 2
                  ? 1216000
                  : 0)
            : i == 0
            ? 4000000
            : i == 4 && j == 1
            ? 900000
            : 0,
      ),
    );
    return item;
  });
  repo.tasks = [
    for (final i in [1, 3, 0, 2, 4, 5])
      DownloadTask(
        id: 't$i',
        libraryItemId: 'i$i',
        title: titles[i],
        sourceUrl: 'https://example.invalid/clip.mp4',
        status: i == 1
            ? TaskStatus.running
            : i == 3
            ? TaskStatus.paused
            : TaskStatus.completed,
        progressBytes: i == 1
            ? 864026624
            : i == 3
            ? 412316860
            : 1997159792,
        totalBytes: 1288490188,
        episodeIndex: i == 1
            ? 7
            : i == 3
            ? 9
            : i == 4
            ? 12
            : null,
        createdAtMs: 1,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
  ];
  final tv = Platform.environment.containsKey('PROBE_TV');
  final large = Platform.environment.containsKey('PROBE_LARGE');
  final scope = ProviderContainer(
    overrides: [
      engineHostProvider.overrideWith((ref) async => FakeReadyEngineHost()),
      engineRepositoryProvider.overrideWithValue(repo),
      shelfProvider.overrideWith(
        (ref) => Shelf(repo.libraryItems, repo.episodesByItemId, {
          'e6-2': 3,
          'e0-0': 2,
          'e4-1': 1,
        }),
      ),
      isTelevisionProvider.overrideWith((ref) async => tv),
    ],
  );
  final router = scope.read(appRouterProvider);
  final key = GlobalKey();
  final size = ValueNotifier(const Size(1440, 900));
  runApp(
    UncontrolledProviderScope(
      container: scope,
      child: MaterialApp.router(
        theme: AppTheme.dark,
        themeMode: ThemeMode.dark,
        routerConfig: router,
        builder: (context, child) => FittedBox(
          child: ValueListenableBuilder(
            valueListenable: size,
            child: child,
            builder: (context, s, child) => RepaintBoundary(
              key: key,
              child: SizedBox.fromSize(
                size: s,
                child: MediaQuery(
                  data: MediaQueryData(
                    size: s,
                    textScaler: TextScaler.linear(large ? 2 : 1),
                    padding: s.width < 600
                        ? const EdgeInsets.only(top: 44, bottom: 24)
                        : EdgeInsets.zero,
                  ),
                  child: child!,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  Future<void> wait(int n) => Future.delayed(Duration(milliseconds: n));
  Future<void> snap(String name) async {
    await wait(950);
    final im =
        await (key.currentContext!.findRenderObject() as RenderRepaintBoundary)
            .toImage();
    await File('${out.path}/$name.png').writeAsBytes(
      (await im.toByteData(
        format: ui.ImageByteFormat.png,
      ))!.buffer.asUint8List(),
    );
    im.dispose();
  }

  await wait(2100);
  if (large) {
    size.value = const Size(320, 640);
    scope.read(progressProvider.notifier).state = {
      't1': (task: repo.tasks.first, speed: 123 * 1024 * 1024),
    };
    router.go('/tasks');
    await snap('tasks-large');
    exit(0);
  }
  if (tv) {
    size.value = const Size(1920, 1080);
    await snap('tv-library');
    router.push('/library/i6');
    await snap('tv-detail');
    exit(0);
  }
  for (final s in const [
    Size(1440, 900),
    Size(1920, 1080),
    Size(820, 1024),
    Size(320, 640),
    Size(390, 844),
    Size(402, 874),
  ]) {
    size.value = s;
    await snap('library-${s.width.toInt()}');
  }
  router.push('/library/i6');
  await snap('detail');
  router.go('/tasks');
  await snap('tasks');
  router.go('/library');
  size.value = const Size(1440, 900);
  await wait(900);
  ScrollPosition? pos;
  void visit(Element e) {
    if (e is StatefulElement && e.state is ScrollableState) {
      final p = (e.state as ScrollableState).position;
      if (p.hasContentDimensions && p.maxScrollExtent > 5000) pos = p;
    }
    e.visitChildren(visit);
  }

  key.currentContext!.visitChildElements(visit);
  final frames = <ui.FrameTiming>[];
  final hz = View.of(key.currentContext!).display.refreshRate;
  log.writeAsStringSync('displayHz=$hz\n', mode: FileMode.append);
  WidgetsBinding.instance.addTimingsCallback(frames.addAll);
  final phases = <int, String>{};
  String? phase;
  void labelFrame(Duration _) {
    final current = phase;
    if (current == null) return;
    phases[ui.PlatformDispatcher.instance.frameData.frameNumber] = current;
    WidgetsBinding.instance.addPostFrameCallback(labelFrame);
  }

  Future<void> stats(String name) async {
    await wait(1200);
    Map<String, num> summary(List<int> v) {
      v.sort();
      return {
        'p50': v[v.length ~/ 2] / 1000,
        'p95': v[(v.length * .95).floor()] / 1000,
        'over16': v.where((x) => x > 16667).length,
        'over8': v.where((x) => x > 8333).length,
      };
    }

    final vsync =
        frames
            .map((e) => e.timestampInMicroseconds(ui.FramePhase.vsyncStart))
            .toList()
          ..sort();
    final gaps = [
      for (int i = 1; i < vsync.length; i++) vsync[i] - vsync[i - 1],
    ]..sort();
    final cadence = <String, num>{
      'seconds': (vsync.last - vsync.first) / 1e6,
      'intervalP50ms': gaps[gaps.length ~/ 2] / 1000,
      'intervalP95ms': gaps[(gaps.length * .95).floor()] / 1000,
      'maxMs': gaps.last / 1000,
      if (hz > 0)
        'gapsOver1.5Periods': gaps.where((d) => d > 1500000 / hz).length,
    };
    log.writeAsStringSync(
      '${jsonEncode({'name': name, 'cadence': cadence, 'budgetMiss': frames.where((f) => f.buildDuration.inMicroseconds > 16667 || f.rasterDuration.inMicroseconds > 16667).length, 'rss': ProcessInfo.currentRss, 'frames': frames.length, 'ui': summary(frames.map((e) => e.buildDuration.inMicroseconds).toList()), 'raster': summary(frames.map((e) => e.rasterDuration.inMicroseconds).toList())})}\n',
      mode: FileMode.append,
    );
    if (name == 'navigation') {
      // Timings arrive in batches. Use engine frame numbers rather than
      // callback arrival times so each transition is charged its own frames.
      final byPhase = <String, List<ui.FrameTiming>>{};
      for (final frame in frames) {
        final key = phases[frame.frameNumber] ?? 'unclassified';
        (byPhase[key] ??= []).add(frame);
      }
      final breakdown = {
        for (final group in byPhase.entries)
          group.key: {
            'count': group.value.length,
            'ui': summary(
              group.value.map((e) => e.buildDuration.inMicroseconds).toList(),
            ),
            'raster': summary(
              group.value.map((e) => e.rasterDuration.inMicroseconds).toList(),
            ),
          },
      };
      log.writeAsStringSync(
        '${jsonEncode({'phases': breakdown})}\n',
        mode: FileMode.append,
      );
    }
    frames.clear();
  }

  // FrameTiming batches may still include frames from the warm-up. Sample
  // delivered frame times inside the four consecutive scrolls separately.
  final scrollTimes = <int>[];
  bool moving = true;
  void collect(Duration stamp) {
    if (!moving) return;
    scrollTimes.add(stamp.inMicroseconds);
    WidgetsBinding.instance.addPostFrameCallback(collect);
  }

  WidgetsBinding.instance.addPostFrameCallback(collect);
  for (int i = 0; i < 4; i++) {
    await pos!.animateTo(
      i.isEven ? 12000 : 0,
      duration: const Duration(milliseconds: 1700),
      curve: Curves.linear,
    );
  }
  moving = false;
  log.writeAsStringSync(
    '${jsonEncode({'scrollTimesUs': scrollTimes.map((v) => v - scrollTimes.first).toList()})}\n',
    mode: FileMode.append,
  );
  await stats('scroll');
  WidgetsBinding.instance.addPostFrameCallback(labelFrame);
  for (int i = 0; i < 8; i++) {
    for (final page in ['tasks', 'add', 'settings', 'library']) {
      phase = page;
      router.go('/$page');
      await wait(250);
    }
    phase = 'openDetail';
    router.push('/library/i6');
    await wait(380);
    phase = 'closeDetail';
    router.pop();
    await wait(320);
  }
  phase = null;
  await stats('navigation');
  if (Platform.environment.containsKey('PROBE_TAPS')) {
    final web = await bootstrapWindowsWebView('${out.path}/webview');
    if (!web) throw StateError('WebView2 required for navigation run');
    size.value = const Size(402, 874);
    await wait(700);
    final binding = WidgetsBinding.instance;
    final routes = ['library', 'browse', 'tasks', 'add', 'settings'];
    final feedback = <int>[];
    var pointer = 100;
    Future<void> tap(int index) async {
      final surface = key.currentContext!.findRenderObject()! as RenderBox;
      final point = surface.localToGlobal(Offset((index + .5) * 402 / 5, 814));
      final sw = Stopwatch()..start();
      binding.handlePointerEvent(
        PointerDownEvent(pointer: ++pointer, position: point),
      );
      await binding.endOfFrame;
      feedback.add(sw.elapsedMicroseconds);
      binding.handlePointerEvent(
        PointerUpEvent(pointer: pointer, position: point),
      );
    }

    for (final index in [1, 2, 3, 4, 0]) {
      await tap(index);
      await wait(450);
      if (router.routeInformationProvider.value.uri.path !=
          '/${routes[index]}') {
        throw StateError('Warm-up tap failed for ${routes[index]}');
      }
      if (index == 3 || index == 4) await snap(routes[index]);
    }
    await wait(1200);
    frames.clear();
    feedback.clear();
    var mismatches = 0;
    for (int i = 0; i < 10; i++) {
      for (final index in [1, 2, 3, 4, 0]) {
        await tap(index);
        await wait(36);
        if (router.routeInformationProvider.value.uri.path !=
            '/${routes[index]}') {
          mismatches++;
        }
      }
    }
    await wait(350);
    feedback.sort();
    log.writeAsStringSync(
      '${jsonEncode({'taps': feedback.length, 'mismatches': mismatches, 'route': router.routeInformationProvider.value.uri.path, 'downToBuildP95ms': feedback[(feedback.length * .95).floor()] / 1000, 'maxMs': feedback.last / 1000})}\n',
      mode: FileMode.append,
    );
    await stats('interrupted');
  }
  if (video != null) {
    void report(String data) =>
        log.writeAsStringSync('$data\n', mode: FileMode.append);
    MediaKit.ensureInitialized();
    final ready = await bootstrapWindowsWebView('${out.path}/webview');
    report('webview=$ready');
    final data = await out.createTemp('downloads');
    final host = await EngineHost.open(data.path);
    host.saveSettings(host.settings().copyWith(maxConcurrency: 4));
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final bytes = await File(video).readAsBytes();
    srv.listen((req) async {
      final r = req.response;
      r.headers.contentType = ContentType('video', 'mp4');
      r.contentLength = bytes.length;
      if (req.method != 'HEAD') {
        for (int i = 0; i < bytes.length; i += 32768) {
          r.add(bytes.sublist(i, (i + 32768).clamp(0, bytes.length)));
          await r.flush();
          await wait(29);
        }
      }
      await r.close();
    });
    final live = <String, DownloadTask>{};
    int events = 0;
    final sub = host.taskEvents.listen((event) {
      if (event.task case final t?) {
        events++;
        live[t.id] = t;
        repo.tasks = live.values.toList();
      }
      repo.emitTaskEvent(event);
    });
    for (int k = 0; k < 4; k++) {
      host.enqueueSingle(
        title: 'Local $k',
        url: 'http://127.0.0.1:${srv.port}/$k.mp4',
      );
    }
    host.startDownloads();
    await wait(800);
    report(
      'running=${host.listTasks().where((t) => t.status == TaskStatus.running).length}',
    );
    if (covers.isNotEmpty) {
      // Exercise independent disk cache keys with the same source material.
      for (int i = 7; i < 270; i++) {
        final path = (await File(
          covers[i % 6],
        ).copy('${out.path}/test-$i.png')).path;
        repo.libraryItems[i] = LibraryItem(
          id: 'i$i',
          kind: LibraryItemKind.single,
          title: '影片 $i',
          createdAtMs: 2000 - i,
          posterPath: path,
        );
      }
      scope.invalidate(shelfProvider);
      await wait(600);
    }
    frames.clear();
    for (int i = 0; i < 4; i++) {
      await pos!.animateTo(
        i.isEven ? 12000 : 0,
        duration: const Duration(milliseconds: 1700),
        curve: Curves.linear,
      );
    }
    await stats('downloads-scroll');
    final response = <int>[];
    for (int i = 0; i < 9; i++) {
      for (final page in ['browse', 'tasks', 'add', 'settings', 'library']) {
        final sw = Stopwatch()..start();
        router.go('/$page');
        await WidgetsBinding.instance.endOfFrame;
        response.add(sw.elapsedMilliseconds);
        await wait(260);
      }
      router.push('/library/i6');
      await wait(365);
      router.pop();
      await wait(285);
    }
    await stats('downloads-navigation');
    response.sort();
    report(
      'nav-first-build-ms p95=${response[(response.length * .95).floor()]} max=${response.last} events=$events status=${host.listTasks().map((t) => t.status.name).join(",")}',
    );
    await sub.cancel();
    host.dispose();
    await srv.close(force: true);
    // A separate, longer playback file keeps the concurrent download load fixed.
    final rounds = extended == null ? 2 : 1;
    final samples = extended == null
        ? 6
        : int.parse(Platform.environment['PROBE_PLAY_SAMPLES'] ?? '50');
    for (int round = 1; round <= rounds; round++) {
      router.push('/play/e2-0');
      for (int i = 0; i < samples; i++) {
        await wait(18000);
        int ms = 0;
        void check(Element e) {
          if (e.widget case Video v) {
            ms = v.controller.player.state.position.inMilliseconds;
          }
          e.visitChildren(check);
        }

        key.currentContext!.visitChildElements(check);
        report(
          'video ms=$ms rss=${ProcessInfo.currentRss} cache=${PaintingBinding.instance.imageCache.currentSizeBytes}',
        );
      }
      router.pop();
      await wait(1400);
      await stats('playback-$round');
      await wait(extended == null ? 3200 : 15000);
      report('returned $round rss=${ProcessInfo.currentRss}');
    }
    await snap('returned');
    report('done rss=${ProcessInfo.currentRss}');
  }
  exit(0);
}
