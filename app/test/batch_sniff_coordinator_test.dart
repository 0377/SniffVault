import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_sniffing/engine/engine_host.dart';
import 'package:video_sniffing/engine/models/ffi_response.dart';
import 'package:video_sniffing/providers/engine_host_provider.dart';
import 'package:video_sniffing/engine/models/download_task.dart';
import 'package:video_sniffing/engine/models/resolve_types.dart';
import 'package:video_sniffing/engine/models/sniff_types.dart';
import 'package:video_sniffing/engine/models/task_status.dart';
import 'package:video_sniffing/features/browse/cookie_store.dart';
import 'package:video_sniffing/providers/batch_sniff_coordinator.dart';
import 'package:video_sniffing/providers/browse_session.dart';
import 'package:video_sniffing/providers/download_coordinator.dart';

import 'fakes/fake_engine_repository.dart';

class _RecordingRepo extends FakeEngineRepository {
  _RecordingRepo({required super.tasks});
  String? rejected;
  int scans = 0;
  @override
  List<ResourceCandidate> sniffUrls(
    List<SniffEvent> events, {
    String? pageUrl,
  }) {
    scans++;
    return super.sniffUrls(events, pageUrl: pageUrl);
  }

  final setTaskMediaUrlCalls = <(String taskId, String mediaUrl)>[];

  @override
  void setTaskMediaUrl(String taskId, String mediaUrl) {
    if (taskId == rejected) {
      throw EngineException(
        const FfiError(kind: 'invalid_arg', message: 'rejected'),
      );
    }
    setTaskMediaUrlCalls.add((taskId, mediaUrl));
  }
}

class _RecordingDownloadCoordinator {
  _RecordingDownloadCoordinator(this.repo);

  final _RecordingRepo repo;
  int ensureDownloadsCalls = 0;

  DownloadCoordinator asDownloadCoordinator() {
    return DownloadCoordinator.forTest(
      repo,
      onInvalidateTasks: () {},
      onInvalidateLibrary: () {},
    );
  }

  void ensureDownloads() {
    ensureDownloadsCalls++;
    asDownloadCoordinator().ensureDownloads();
  }
}

DownloadTask _needsSniffChild({
  required String id,
  required int episodeIndex,
  required String sourceUrl,
  required String parentId,
}) {
  return DownloadTask(
    id: id,
    parentId: parentId,
    episodeIndex: episodeIndex,
    title: '第 $episodeIndex 集',
    sourceUrl: sourceUrl,
    status: TaskStatus.needsSniff,
    progressBytes: 0,
    createdAtMs: 1,
    updatedAtMs: 1,
  );
}

void main() {
  _RecordingRepo batch(int count) => _RecordingRepo(
    tasks: [
      for (var i = 1; i <= count; i++)
        _needsSniffChild(
          id: 'ep$i',
          episodeIndex: i,
          sourceUrl: 'http://x/ep$i',
          parentId: 'p',
        ),
    ],
  );
  ResourceCandidate clip(String page) => ResourceCandidate(
    id: page,
    url: '$page.mp4',
    kind: MediaKind.mp4,
    pageUrl: page,
  );

  test('cancel via provider after navigation stops the original run', () async {
    final repo = batch(2);
    final container = ProviderContainer(
      overrides: [engineRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);
    final session = container.read(browseSessionProvider);
    final loaded = <Uri>[];
    final run = container
        .read(batchSniffCoordinatorProvider)
        .start(
          parentId: 'p',
          loadUrl: (uri) async {
            loaded.add(uri);
            session.onTopLevelNavigation(uri);
            session.candidates = [clip(uri.toString())];
          },
        );
    await container.pump();
    container.read(batchSniffCoordinatorProvider).cancel();
    await run;
    expect(loaded, hasLength(1));
    expect(repo.setTaskMediaUrlCalls, isEmpty);
  });

  test(
    'idle page is not scanned repeatedly and stalled navigation times out',
    () async {
      final repo = batch(3);
      final session = BrowseSession(
        repo: repo,
        cookies: FakeCookieExporter(null),
        sniffDelay: Duration.zero,
      );
      addTearDown(session.dispose);
      final coordinator = BatchSniffCoordinator.forTest(
        repo: repo,
        session: session,
        ensureDownloads: () {},
        episodeTimeout: const Duration(milliseconds: 60),
      );
      final stalled = Completer<void>();
      await coordinator
          .start(
            parentId: 'p',
            loadUrl: (uri) async {
              session.onTopLevelNavigation(uri);
              if (uri.path == '/ep1') {
                session.onHookEvent(
                  const SniffEvent(
                    url: 'http://x/api',
                    initiator: SniffInitiator.subResource,
                  ),
                );
              } else if (uri.path == '/ep2') {
                await stalled.future;
              } else {
                session.candidates = [clip(uri.toString())];
              }
            },
          )
          .timeout(const Duration(seconds: 1));
      stalled.complete();
      expect(repo.scans, 1);
      expect(repo.setTaskMediaUrlCalls, [('ep3', 'http://x/ep3.mp4')]);
    },
  );

  test('cancel interrupts a navigation that never returns', () async {
    final repo = batch(2);
    final session = BrowseSession(
      repo: repo,
      cookies: FakeCookieExporter(null),
    );
    addTearDown(session.dispose);
    final coordinator = BatchSniffCoordinator.forTest(
      repo: repo,
      session: session,
      ensureDownloads: () {},
    );
    final stalled = Completer<void>();
    final run = coordinator.start(
      parentId: 'p',
      loadUrl: (uri) => stalled.future,
    );
    coordinator.cancel();
    await run.timeout(const Duration(seconds: 1));
    stalled.complete();
    expect(repo.setTaskMediaUrlCalls, isEmpty);
  });

  test(
    'skip changed page, stale candidates, timeout and rejection, then resume',
    () async {
      final repo = batch(5)..rejected = 'ep4';
      final session = BrowseSession(
        repo: repo,
        cookies: FakeCookieExporter(null),
      );
      addTearDown(session.dispose);
      var starts = 0;
      final coordinator = BatchSniffCoordinator.forTest(
        repo: repo,
        session: session,
        ensureDownloads: () {
          starts++;
        },
        episodeTimeout: const Duration(milliseconds: 50),
      );
      var done = false;
      await coordinator.start(
        parentId: 'p',
        loadUrl: (uri) async {
          session.onTopLevelNavigation(uri);
          if (uri.path == '/ep1') {
            session.onTopLevelNavigation(Uri.parse('http://x/other'));
            session.candidates = [clip('http://x/other')];
          } else if (uri.path == '/ep2') {
            session.candidates = [clip('http://x/ep1')];
          } else if (uri.path != '/ep3') {
            session.candidates = [clip(uri.toString())];
          }
        },
        onComplete: () {
          done = true;
        },
      );
      expect(done, isTrue);
      expect(repo.setTaskMediaUrlCalls, [('ep5', 'http://x/ep5.mp4')]);
      expect(starts, 1);
    },
  );

  test('direct media events win over earlier incidental requests', () {
    final chosen = pickSniffCandidate(
      [clip('http://x/ad'), clip('http://x/main')],
      const [
        SniffEvent(url: 'http://x/main.mp4', initiator: SniffInitiator.media),
      ],
    );
    expect(chosen?.url, 'http://x/main.mp4');
    expect(MediaKind.fromJson('webm').jsonValue, 'webm');
  });

  test('pickSniffCandidate prefers hls then media initiator', () {
    const events = [
      SniffEvent(url: 'http://x/a.mp4', initiator: SniffInitiator.media),
      SniffEvent(url: 'http://x/b.m3u8', initiator: SniffInitiator.subResource),
      SniffEvent(url: 'http://x/c.m3u8', initiator: SniffInitiator.media),
    ];
    const candidates = [
      ResourceCandidate(id: '1', url: 'http://x/a.mp4', kind: MediaKind.mp4),
      ResourceCandidate(id: '2', url: 'http://x/b.m3u8', kind: MediaKind.hls),
      ResourceCandidate(id: '3', url: 'http://x/c.m3u8', kind: MediaKind.hls),
    ];

    final picked = pickSniffCandidate(candidates, events);
    expect(picked?.url, 'http://x/c.m3u8');
  });

  test(
    'W14 batch sniff loads needs_sniff children in episode_index order',
    () async {
      const parentId = 'parent-1';
      final repo = _RecordingRepo(
        tasks: [
          const DownloadTask(
            id: parentId,
            title: 'series',
            sourceUrl: 'http://x/list',
            status: TaskStatus.running,
            progressBytes: 0,
            createdAtMs: 1,
            updatedAtMs: 1,
          ),
          _needsSniffChild(
            id: 'child-2',
            parentId: parentId,
            episodeIndex: 2,
            sourceUrl: 'http://x/ep2',
          ),
          _needsSniffChild(
            id: 'child-1',
            parentId: parentId,
            episodeIndex: 1,
            sourceUrl: 'http://x/ep1',
          ),
        ],
      );
      final session = BrowseSession(
        repo: repo,
        cookies: FakeCookieExporter(null),
      );
      final downloads = _RecordingDownloadCoordinator(repo);
      final loadedUrls = <String>[];

      repo.sniffResults = const [
        ResourceCandidate(
          id: 'm',
          url: 'http://x/media.m3u8',
          kind: MediaKind.hls,
        ),
      ];

      final coordinator = BatchSniffCoordinator.forTest(
        repo: repo,
        session: session,
        ensureDownloads: downloads.ensureDownloads,
        episodeTimeout: const Duration(seconds: 1),
      );

      await coordinator.start(
        parentId: parentId,
        loadUrl: (uri) async {
          loadedUrls.add(uri.toString());
          session.onTopLevelNavigation(uri);
          session.onHookEvent(
            const SniffEvent(
              url: 'http://x/media.m3u8',
              initiator: SniffInitiator.media,
            ),
          );
        },
      );

      expect(loadedUrls, ['http://x/ep1', 'http://x/ep2']);
      expect(repo.setTaskMediaUrlCalls, [
        ('child-1', 'http://x/media.m3u8'),
        ('child-2', 'http://x/media.m3u8'),
      ]);
      expect(downloads.ensureDownloadsCalls, 2);
    },
  );

  test('cancel after first episode does not load second episode', () async {
    const parentId = 'parent-1';
    final repo = _RecordingRepo(
      tasks: [
        _needsSniffChild(
          id: 'child-1',
          parentId: parentId,
          episodeIndex: 1,
          sourceUrl: 'http://x/ep1',
        ),
        _needsSniffChild(
          id: 'child-2',
          parentId: parentId,
          episodeIndex: 2,
          sourceUrl: 'http://x/ep2',
        ),
      ],
    );
    final session = BrowseSession(
      repo: repo,
      cookies: FakeCookieExporter(null),
    );
    final downloads = _RecordingDownloadCoordinator(repo);
    repo.sniffResults = const [
      ResourceCandidate(
        id: 'm',
        url: 'http://x/media.m3u8',
        kind: MediaKind.hls,
      ),
    ];

    late final BatchSniffCoordinator coordinator;
    coordinator = BatchSniffCoordinator.forTest(
      repo: repo,
      session: session,
      ensureDownloads: () {
        downloads.ensureDownloads();
        if (downloads.ensureDownloadsCalls == 1) {
          coordinator.cancel();
        }
      },
      episodeTimeout: const Duration(seconds: 1),
    );
    final loadedUrls = <String>[];
    var onCompleteCalls = 0;

    await coordinator.start(
      parentId: parentId,
      loadUrl: (uri) async {
        loadedUrls.add(uri.toString());
        session.onTopLevelNavigation(uri);
        session.onHookEvent(
          const SniffEvent(
            url: 'http://x/media.m3u8',
            initiator: SniffInitiator.media,
          ),
        );
      },
      onComplete: () => onCompleteCalls++,
    );

    expect(loadedUrls, ['http://x/ep1']);
    expect(repo.setTaskMediaUrlCalls.length, 1);
    expect(onCompleteCalls, 0);
  });

  test('cancel stops remaining episodes', () async {
    const parentId = 'parent-1';
    final repo = _RecordingRepo(
      tasks: [
        _needsSniffChild(
          id: 'child-1',
          parentId: parentId,
          episodeIndex: 1,
          sourceUrl: 'http://x/ep1',
        ),
        _needsSniffChild(
          id: 'child-2',
          parentId: parentId,
          episodeIndex: 2,
          sourceUrl: 'http://x/ep2',
        ),
      ],
    );
    final session = BrowseSession(
      repo: repo,
      cookies: FakeCookieExporter(null),
    );
    final downloads = _RecordingDownloadCoordinator(repo);
    repo.sniffResults = const [
      ResourceCandidate(
        id: 'm',
        url: 'http://x/media.m3u8',
        kind: MediaKind.hls,
      ),
    ];

    final coordinator = BatchSniffCoordinator.forTest(
      repo: repo,
      session: session,
      ensureDownloads: downloads.ensureDownloads,
      episodeTimeout: const Duration(seconds: 1),
    );
    var onCompleteCalls = 0;

    final run = coordinator.start(
      parentId: parentId,
      loadUrl: (uri) async {
        session.onTopLevelNavigation(uri);
        session.onHookEvent(
          const SniffEvent(
            url: 'http://x/media.m3u8',
            initiator: SniffInitiator.media,
          ),
        );
        if (uri.toString().endsWith('ep2')) {
          coordinator.cancel();
        }
      },
      onComplete: () => onCompleteCalls++,
    );

    await run;

    expect(repo.setTaskMediaUrlCalls.length, 1);
    expect(downloads.ensureDownloadsCalls, 1);
    expect(onCompleteCalls, 0);
  });

  test('restart after cancel starts a new run', () async {
    const parentId = 'parent-1';
    final repo = _RecordingRepo(
      tasks: [
        _needsSniffChild(
          id: 'child-1',
          parentId: parentId,
          episodeIndex: 1,
          sourceUrl: 'http://x/ep1',
        ),
      ],
    );
    final session = BrowseSession(
      repo: repo,
      cookies: FakeCookieExporter(null),
    );
    final downloads = _RecordingDownloadCoordinator(repo);
    repo.sniffResults = const [
      ResourceCandidate(
        id: 'm',
        url: 'http://x/media.m3u8',
        kind: MediaKind.hls,
      ),
    ];

    final coordinator = BatchSniffCoordinator.forTest(
      repo: repo,
      session: session,
      ensureDownloads: downloads.ensureDownloads,
      episodeTimeout: const Duration(seconds: 1),
    );

    final first = coordinator.start(
      parentId: parentId,
      loadUrl: (uri) async {
        session.onTopLevelNavigation(uri);
        coordinator.cancel();
      },
    );
    await first;

    final second = coordinator.start(
      parentId: parentId,
      loadUrl: (uri) async {
        session.onTopLevelNavigation(uri);
        session.onHookEvent(
          const SniffEvent(
            url: 'http://x/media.m3u8',
            initiator: SniffInitiator.media,
          ),
        );
      },
    );
    await second;

    expect(repo.setTaskMediaUrlCalls.length, 1);
    expect(downloads.ensureDownloadsCalls, 1);
  });
}

class FakeCookieExporter implements CookieExporter {
  FakeCookieExporter(this.header);

  final String? header;

  @override
  Future<String?> cookieHeaderFor(Uri page) async => header;
}
