import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_sniffing/engine/engine_host.dart';
import 'package:video_sniffing/features/browse/browse_url.dart';
import 'package:video_sniffing/engine/models/download_task.dart';
import 'package:video_sniffing/engine/models/resolve_types.dart';
import 'package:video_sniffing/engine/models/sniff_types.dart';
import 'package:video_sniffing/engine/models/task_status.dart';
import 'package:video_sniffing/providers/browse_session.dart';
import 'package:video_sniffing/providers/download_coordinator.dart';
import 'package:video_sniffing/providers/engine_host_provider.dart';
import 'package:video_sniffing/providers/engine_repository.dart';

const batchSniffEpisodeTimeout = Duration(seconds: 15);

ResourceCandidate? pickSniffCandidate(
  List<ResourceCandidate> candidates,
  List<SniffEvent> events,
) {
  final mediaUrls = events
      .where((event) => event.initiator == SniffInitiator.media)
      .map((event) => event.url)
      .toSet();
  for (final kind in [MediaKind.hls, MediaKind.mp4, MediaKind.webm]) {
    final matches = candidates.where((c) => c.kind == kind);
    if (matches.isNotEmpty) {
      return matches.firstWhere(
        (c) => mediaUrls.contains(c.url),
        orElse: () => matches.first,
      );
    }
  }
  return null;
}

typedef BatchSniffLoadUrl = Future<void> Function(Uri url);
typedef BatchSniffEnsureDownloads = void Function();
typedef BatchSniffProgress = void Function(int current, int total);

class BatchSniffCoordinator {
  BatchSniffCoordinator._({
    required this._repo,
    required this._session,
    required this._ensureDownloads,
    required this._episodeTimeout,
  });

  factory BatchSniffCoordinator(Ref ref) {
    return BatchSniffCoordinator._(
      repo: ref.watch(engineRepositoryProvider),
      session: ref.watch(browseSessionProvider.notifier),
      ensureDownloads: () =>
          ref.read(downloadCoordinatorProvider).ensureDownloads(),
      episodeTimeout: batchSniffEpisodeTimeout,
    );
  }

  factory BatchSniffCoordinator.forTest({
    required EngineRepository repo,
    required BrowseSession session,
    required BatchSniffEnsureDownloads ensureDownloads,
    Duration episodeTimeout = batchSniffEpisodeTimeout,
  }) {
    return BatchSniffCoordinator._(
      repo: repo,
      session: session,
      ensureDownloads: ensureDownloads,
      episodeTimeout: episodeTimeout,
    );
  }

  final EngineRepository _repo;
  final BrowseSession _session;
  final BatchSniffEnsureDownloads _ensureDownloads;
  final Duration _episodeTimeout;

  bool _cancelled = false;
  VoidCallback? _interruptEpisode;
  Future<void>? _runFuture;

  void cancel() {
    _cancelled = true;
    _interruptEpisode?.call();
  }

  Future<void> start({
    required String parentId,
    required BatchSniffLoadUrl loadUrl,
    VoidCallback? onComplete,
    BatchSniffProgress? onProgress,
  }) async {
    final previous = _runFuture;
    if (previous != null) {
      if (!_cancelled) {
        return previous;
      }
      await previous;
    }

    _cancelled = false;
    final run = _run(
      parentId: parentId,
      loadUrl: loadUrl,
      onComplete: onComplete,
      onProgress: onProgress,
    );
    _runFuture = run;
    try {
      await run;
    } finally {
      if (identical(_runFuture, run)) {
        _runFuture = null;
      }
    }
  }

  Future<void> _run({
    required String parentId,
    required BatchSniffLoadUrl loadUrl,
    VoidCallback? onComplete,
    BatchSniffProgress? onProgress,
  }) async {
    final children = _needsSniffChildren(parentId);
    final total = children.length;
    for (var index = 0; index < children.length; index++) {
      if (_cancelled) {
        break;
      }
      onProgress?.call(index + 1, total);
      try {
        await _processEpisode(children[index], loadUrl);
      } on EngineException catch (error) {
        // A rejected candidate or a task changed while the page was loading.
        if (error.error.kind != 'invalid_arg') rethrow;
      }
    }
    if (!_cancelled) {
      onComplete?.call();
    }
  }

  List<DownloadTask> _needsSniffChildren(String parentId) {
    final children = _repo
        .listTasks()
        .where(
          (task) =>
              task.parentId == parentId && task.status == TaskStatus.needsSniff,
        )
        .toList();
    children.sort(
      (a, b) => (a.episodeIndex ?? 0).compareTo(b.episodeIndex ?? 0),
    );
    return children;
  }

  Future<void> _processEpisode(
    DownloadTask task,
    BatchSniffLoadUrl loadUrl,
  ) async {
    if (_cancelled) {
      return;
    }
    final uri = parseBrowseUrl(task.sourceUrl);
    if (uri == null) return;
    final result = Completer<ResourceCandidate?>();
    void interrupt() {
      if (!result.isCompleted) result.complete(null);
    }

    _interruptEpisode = interrupt;
    final timeout = Timer(_episodeTimeout, interrupt);
    VoidCallback? listener;
    try {
      // The WebView starts a new session synchronously, but its platform call
      // may never return. Cancellation and timeout cover both phases.
      final loading = loadUrl(uri);
      final navigation = _session.navigationId;
      bool active() =>
          !_cancelled &&
          _session.navigationId == navigation &&
          _session.currentUrl == uri;
      await Future.any<void>([loading, result.future.then<void>((_) {})]);
      if (result.isCompleted || !active()) return;

      void check() {
        if (result.isCompleted) return;
        if (!active()) {
          interrupt();
          return;
        }
        final candidates = _session.candidates
            .where((c) => c.pageUrl == null || Uri.tryParse(c.pageUrl!) == uri)
            .toList();
        if (candidates.isEmpty) return;
        final picked = pickSniffCandidate(candidates, _session.sniffEvents);
        if (picked != null) result.complete(picked);
      }

      listener = check;
      _session.addListener(check);
      check();
      final candidate = await result.future;
      if (candidate == null || !active()) return;
      _repo.setTaskMediaUrl(task.id, candidate.url);
      _ensureDownloads();
    } finally {
      timeout.cancel();
      if (listener != null) _session.removeListener(listener);
      _interruptEpisode = null;
    }
  }
}

final batchSniffCoordinatorProvider = Provider<BatchSniffCoordinator>((ref) {
  final coordinator = BatchSniffCoordinator(ref);
  ref.onDispose(coordinator.cancel);
  return coordinator;
});
