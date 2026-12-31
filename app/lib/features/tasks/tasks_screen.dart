import '../../providers/engine_repository.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_sniffing/engine/engine_host.dart';
import 'package:video_sniffing/engine/models/download_task.dart';
import 'package:video_sniffing/features/tasks/widgets/download_log_panel.dart';
import 'package:video_sniffing/features/tasks/widgets/parent_task_group.dart';
import 'package:video_sniffing/features/tasks/widgets/retry_url_dialog.dart';
import 'package:video_sniffing/features/tasks/widgets/task_tile.dart';
import 'package:video_sniffing/providers/download_coordinator.dart';
import 'package:video_sniffing/providers/download_logs_provider.dart';
import 'package:video_sniffing/providers/engine_host_provider.dart';
import 'package:video_sniffing/providers/tasks_provider.dart';
import 'package:video_sniffing/ui/error_presenter.dart';

import 'package:go_router/go_router.dart';
import '../../engine/models/task_status.dart';
import '../../ui/app_theme.dart';
import '../../ui/storage.dart';

class TasksScreen extends ConsumerWidget {
  const TasksScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(tasksProvider);
    final byId = {for (final t in tasks) t.id: t};
    final groups = <String, List<DownloadTask>>{};
    final childrenById = <String, List<DownloadTask>>{};
    for (final task in tasks) {
      if (task.parentId != null) {
        (childrenById[task.parentId!] ??= []).add(task);
        continue;
      }
      final section = switch (task.status) {
        TaskStatus.completed => '已完成',
        TaskStatus.cancelled => '已取消',
        TaskStatus.failed => '失败',
        _ => '进行中',
      };
      (groups[section] ??= []).add(task);
    }
    final wide = context.desktop;
    final repo = ref.read(engineRepositoryProvider);
    ref.watch(downloadCoordinatorProvider);
    final load = repo is EngineHostRepository
        ? ref.watch(taskSnapshotProvider)
        : null;
    Widget row(DownloadTask root) {
      final children = childrenById[root.id] ?? const <DownloadTask>[];
      return ParentTaskGroup(
        key: ValueKey(root.id),
        parent: root,
        children: children,
        onPause: (id) => _perform(context, ref, _TaskAction.pause, [id]),
        onCancel: (id) => _perform(context, ref, _TaskAction.cancel, [id]),
        onResume: (id) => _perform(context, ref, _TaskAction.resume, [id]),
        onRetry: (id) => _perform(context, ref, _TaskAction.retry, [id]),
        onRestore: (id) => _perform(context, ref, _TaskAction.restore, [id]),
        onBatchRetry: () => _perform(context, ref, _TaskAction.retry, [
          for (final c in children.where(taskCanRetry)) c.id,
        ]),
        onEditUrlRetry: (task) => editUrlRetry(context, ref, task),
      );
    }

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: wide ? Cinema.gutter : 20),
          child: Column(
            children: [
              SizedBox(
                height: wide ? 100 : 69,
                child: Row(
                  children: [
                    Expanded(child: Text('下载任务', style: Cinema.heading(wide))),
                    IconButton(
                      tooltip: '添加视频',
                      onPressed: () => context.go('/add'),
                      icon: const Icon(Icons.add, size: 26),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: CustomScrollView(
                  key: const Key('tasks_list'),
                  slivers: [
                    if (load?.hasError == true)
                      SliverToBoxAdapter(
                        child: TextButton(
                          onPressed: () => ref.invalidate(taskSnapshotProvider),
                          child: const Text('任务读取失败，重试'),
                        ),
                      )
                    else if (load != null && !load.hasValue)
                      SliverList.builder(
                        itemCount: 3,
                        itemBuilder: (_, i) =>
                            const Card(child: SizedBox(height: 72)),
                      )
                    else if (groups.isEmpty)
                      const SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(child: Text('暂无下载任务，去「添加」粘贴 URL')),
                      ),
                    for (final label in ['进行中', '失败', '已完成', '已取消'])
                      if (groups.containsKey(label)) ...[
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.only(
                              top: label == '进行中' ? 10 : 24,
                              bottom: 10,
                            ),
                            child: Row(
                              children: [
                                Text(label, style: Cinema.section(wide)),
                                const SizedBox(width: 10),
                                Text(
                                  '${groups[label]!.length}',
                                  style: TextStyle(
                                    color: context.colors.onSurfaceVariant,
                                  ),
                                ),
                                if (label == '进行中') ...[
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Align(
                                      alignment: Alignment.centerRight,
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: _TotalSpeed(byId),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        SliverList.builder(
                          itemCount: groups[label]!.length,
                          itemBuilder: (_, i) => row(groups[label]![i]),
                        ),
                      ],
                    SliverToBoxAdapter(
                      child: ExpansionTile(
                        key: const PageStorageKey('logs'),
                        tilePadding: EdgeInsets.zero,
                        title: const Text('下载日志'),
                        children: [
                          Consumer(
                            builder: (context, ref, _) {
                              final logs = ref.watch(downloadLogsProvider);
                              if (logs.isEmpty) {
                                return const ListTile(title: Text('暂无日志'));
                              }
                              return DownloadLogPanel(
                                entries: logs,
                                tasksById: byId,
                                onClear: () => ref
                                    .read(downloadLogsProvider.notifier)
                                    .clear(),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TotalSpeed extends ConsumerWidget {
  const _TotalSpeed(this.byId);
  final Map<String, DownloadTask> byId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final speed = ref.watch(
      progressProvider.select(
        (m) => m.values.fold<int>(
          0,
          (sum, s) => sum + (currentProgress(byId[s.task.id], s)?.speed ?? 0),
        ),
      ),
    );
    if (speed <= 0) return const SizedBox.shrink();
    return Text(
      '↓  ${bytesLabel(speed)}/s',
      style: TextStyle(color: context.colors.primary, fontSize: 13),
    );
  }
}

Future<void> editUrlRetry(
  BuildContext context,
  WidgetRef ref,
  DownloadTask task,
) async {
  final url = await showRetryUrlDialog(context, initialUrl: task.sourceUrl);
  if (url == null || !context.mounted) {
    return;
  }
  await _perform(context, ref, _TaskAction.retry, [task.id], url: url);
}

enum _TaskAction { pause, cancel, resume, retry, restore }

Future<void> _perform(
  BuildContext context,
  WidgetRef ref,
  _TaskAction action,
  List<String> ids, {
  String? url,
}) async {
  final repo = ref.read(engineRepositoryProvider);
  try {
    await repo.runOffThread((r) {
      for (final id in ids) {
        switch (action) {
          case _TaskAction.pause:
            r.pauseTask(id);
          case _TaskAction.cancel:
            r.cancelTask(id);
          case _TaskAction.resume:
            r.resumeTask(id);
          case _TaskAction.restore:
            r.restoreTask(id);
          case _TaskAction.retry:
            r.retryTask(id, newUrl: url);
        }
      }
    });
    if (!context.mounted) return;
    ref.invalidate(taskSnapshotProvider);
    ref.invalidate(tasksProvider);
    if (action != _TaskAction.pause && action != _TaskAction.cancel) {
      ref.read(downloadCoordinatorProvider).ensureDownloads();
    }
  } on EngineException catch (e) {
    final message = presentEngineError(e);
    if (message != null && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }
}
