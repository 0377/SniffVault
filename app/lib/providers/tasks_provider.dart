import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:video_sniffing/engine/models/download_task.dart';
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
bool usesSegments(DownloadTask t) => (t.resolvedMediaUrl ?? t.sourceUrl)
    .split('?')
    .first
    .toLowerCase()
    .contains('.m3u8');

final tasksProvider = Provider<List<DownloadTask>>((ref) {
  ref.watch(engineHostProvider);
  final repo = ref.watch(engineRepositoryProvider);
  if (repo is EngineHostRepository) {
    return ref.watch(taskSnapshotProvider).value ?? const [];
  }
  return repo.listTasks();
});
