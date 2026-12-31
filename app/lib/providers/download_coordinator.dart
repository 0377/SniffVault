import 'dart:async';
import '../engine/models/download_task.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_sniffing/engine/engine_host.dart';
import 'package:video_sniffing/engine/models/task_event.dart';
import 'package:video_sniffing/engine/models/task_status.dart';
import 'package:video_sniffing/engine/models/download_log_entry.dart';
import 'package:video_sniffing/providers/download_logs_provider.dart';
import 'package:video_sniffing/providers/engine_host_provider.dart';
import 'package:video_sniffing/providers/engine_repository.dart';
import 'package:video_sniffing/providers/library_provider.dart';
import 'package:video_sniffing/providers/tasks_provider.dart';

typedef InvalidateCallback = void Function();
typedef AppendDownloadLog = void Function(DownloadLogEntry entry);

class DownloadCoordinator {
  DownloadCoordinator._(
    this._repo, {
    required this._onInvalidateTasks,
    required this._onInvalidateLibrary,
    required this._onAppendLog,
    this.publish,
    bool startup = true,
  }) {
    _subscription = _repo.taskEvents.listen(_onEvent);
    if (startup) _startQueuedDownloadsIfNeeded();
  }

  factory DownloadCoordinator(Ref ref, EngineRepository repo) {
    final coordinator = DownloadCoordinator._(
      repo,
      startup: repo is! EngineHostRepository,
      publish: (map) => ref.read(progressProvider.notifier).state = map,
      onInvalidateTasks: () {
        ref.invalidate(taskSnapshotProvider);
        ref.invalidate(tasksProvider);
      },
      onInvalidateLibrary: () => ref.invalidate(shelfProvider),
      onAppendLog: (entry) =>
          ref.read(downloadLogsProvider.notifier).append(entry),
    );
    if (repo is EngineHostRepository) {
      ref.read(taskSnapshotProvider.future).then((tasks) {
        if (!coordinator._disposed &&
            tasks.any(
              (t) =>
                  t.status == TaskStatus.queued ||
                  t.status == TaskStatus.running,
            )) {
          coordinator.ensureDownloads();
        }
      }, onError: (Object _) {});
    }
    return coordinator;
  }

  factory DownloadCoordinator.forTest(
    EngineRepository repo, {
    required InvalidateCallback onInvalidateTasks,
    required InvalidateCallback onInvalidateLibrary,
    AppendDownloadLog? onAppendLog,
  }) {
    return DownloadCoordinator._(
      repo,
      onInvalidateTasks: onInvalidateTasks,
      onInvalidateLibrary: onInvalidateLibrary,
      onAppendLog: onAppendLog ?? (_) {},
    );
  }

  final EngineRepository _repo;
  final InvalidateCallback _onInvalidateTasks;
  final InvalidateCallback _onInvalidateLibrary;
  final AppendDownloadLog _onAppendLog;
  StreamSubscription<TaskEvent>? _subscription;
  var _workerActive = false;

  void _startQueuedDownloadsIfNeeded() {
    final hasRunnable = _repo.listTasks().any(
      (task) =>
          task.status == TaskStatus.queued || task.status == TaskStatus.running,
    );
    if (hasRunnable) {
      ensureDownloads();
    }
  }

  void ensureDownloads() {
    if (_workerActive) {
      return;
    }
    try {
      _repo.startDownloads();
      _workerActive = true;
    } on EngineException catch (e) {
      final msg = e.error.message.toLowerCase();
      if (!msg.contains('downloads already running')) {
        rethrow;
      }
      _workerActive = true;
    }
  }

  final void Function(Map<String, Sample>)? publish;
  final _pending = <String, DownloadTask>{};
  final _samples = <String, Sample>{};
  Timer? _timer;
  bool _disposed = false;
  void _flush() {
    _timer = null;
    if (_pending.isEmpty) return;
    bool first = false;
    for (final task in _pending.values) {
      final prev = _samples[task.id]?.task;
      if (prev == null) first = true;
      final ms = task.updatedAtMs - (prev?.updatedAtMs ?? task.updatedAtMs);
      final delta = task.progressBytes - (prev?.progressBytes ?? 0);
      final speed = ms > 0 && delta > 0 && !usesSegments(task)
          ? (delta * 1000 / ms).round()
          : 0;
      _samples[task.id] = (task: task, speed: speed);
    }
    _pending.clear();
    if (first) _onInvalidateTasks();
    publish?.call({..._samples});
  }

  void _onEvent(TaskEvent event) {
    switch (event.kind) {
      case TaskEventKind.workerStopped:
        _workerActive = false;
        _pending.clear();
        _samples.clear();
        publish?.call({});
        _onInvalidateTasks();
      case TaskEventKind.taskUpdated:
        final task = event.task;
        if (task != null && task.status == TaskStatus.running) {
          _pending[task.id] = task;
          _timer ??= Timer(const Duration(milliseconds: 160), _flush);
          return;
        }
        _pending.remove(task?.id);
        if (_samples.remove(task?.id) != null) publish?.call({..._samples});
        _onInvalidateTasks();
        if (task != null && task.status == TaskStatus.completed) {
          _onInvalidateLibrary();
        }
      case TaskEventKind.log:
        final log = event.log;
        if (log != null) {
          _onAppendLog(log);
        }
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _subscription?.cancel();
  }
}

final downloadCoordinatorProvider = Provider<DownloadCoordinator>((ref) {
  final repo = ref.watch(engineRepositoryProvider);
  final coordinator = DownloadCoordinator(ref, repo);
  ref.onDispose(coordinator.dispose);
  return coordinator;
});
