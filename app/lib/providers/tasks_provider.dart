import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:video_sniffing/engine/models/download_task.dart';
import 'package:video_sniffing/engine/models/task_status.dart';
import 'package:video_sniffing/providers/engine_host_provider.dart';

import 'engine_repository.dart';

final taskSnapshotProvider = FutureProvider<List<DownloadTask>>((ref) {
  final repo = ref.watch(engineRepositoryProvider);
  if (repo is EngineHostRepository) {
    return repo.background((host) => host.listTasks());
  }
  return repo.listTasks();
});
typedef Sample = ({DownloadTask task, int speed});
final progressProvider = StateProvider<Map<String, Sample>>((ref) => {});

// A delayed sample must not undo a pause, cancellation or completion.
Sample? currentProgress(DownloadTask? task, Sample? sample) {
  if (task == null || task.status != TaskStatus.running || sample == null) {
    return null;
  }
  return sample.task.updatedAtMs >= task.updatedAtMs ? sample : null;
}

bool usesSegments(DownloadTask task) {
  final uri = Uri.tryParse(task.resolvedMediaUrl ?? task.sourceUrl);
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.path.toLowerCase().endsWith('.m3u8');
}

final tasksProvider = Provider<List<DownloadTask>>((ref) {
  ref.watch(engineHostProvider);
  final repo = ref.watch(engineRepositoryProvider);
  if (repo is EngineHostRepository) {
    return ref.watch(taskSnapshotProvider).value ?? const [];
  }
  return repo.listTasks();
});
