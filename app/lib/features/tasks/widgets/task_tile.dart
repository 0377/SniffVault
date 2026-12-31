import 'dart:io';
import '../../../ui/app_theme.dart';
import '../../../ui/storage.dart';
import '../../../providers/tasks_provider.dart';
import '../../library/widgets/poster_thumbnail.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_sniffing/engine/models/download_task.dart';
import 'package:video_sniffing/engine/models/task_error.dart';
import 'package:video_sniffing/engine/models/task_status.dart';

double? taskProgressFraction(DownloadTask task) {
  final total = task.totalBytes;
  if (total == null || total == 0) return null;
  return (task.progressBytes / total).clamp(0, 1);
}

String? taskRunningStatusText(DownloadTask task) {
  if (task.status != TaskStatus.running) {
    return null;
  }
  final total = task.totalBytes;
  if (total != null && total > 0) {
    return '下载中 ${task.progressBytes}/$total 分片';
  }
  return '下载中…';
}

String taskStatusLabel(TaskStatus status) {
  return switch (status) {
    TaskStatus.queued => '排队中',
    TaskStatus.running => '下载中',
    TaskStatus.paused => '已暂停',
    TaskStatus.needsSniff => '待嗅探',
    TaskStatus.completed => '已完成',
    TaskStatus.failed => '失败',
    TaskStatus.cancelled => '已取消',
  };
}

bool taskCanRetry(DownloadTask task) {
  return task.status == TaskStatus.failed &&
      task.errorMessage != TaskError.needsSniff;
}

bool taskCanRestore(DownloadTask task) {
  return task.status == TaskStatus.cancelled;
}

class TaskTile extends StatelessWidget {
  const TaskTile({
    super.key,
    required this.task,
    this.posterPath,
    this.speed = 0,
    required this.onPause,
    required this.onResume,
    required this.onCancel,
    required this.onRetry,
    required this.onRestore,
    this.onEditUrlRetry,
  });

  final DownloadTask task;
  final String? posterPath;
  final int speed;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onCancel;
  final VoidCallback onRetry;
  final VoidCallback onRestore;
  final VoidCallback? onEditUrlRetry;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final running = task.status == TaskStatus.running;
    final paused = task.status == TaskStatus.paused;
    final completed = task.status == TaskStatus.completed;
    final segment = usesSegments(task);
    final fraction = taskProgressFraction(task);
    final color = running ? c.primary : c.onSurfaceVariant;
    final title =
        task.episodeIndex != null &&
            !RegExp(r'第\s*\d+\s*集').hasMatch(task.title)
        ? '${task.title} · 第 ${task.episodeIndex} 集'
        : task.title;
    final subtitle = running
        ? segment
              ? taskRunningStatusText(task)!
              : task.totalBytes == null
              ? '下载中…'
              : '${bytesLabel(task.progressBytes)} / ${bytesLabel(task.totalBytes!)}'
        : task.status == TaskStatus.failed && task.errorMessage != null
        ? '失败：${task.errorMessage}'
        : taskStatusLabel(task.status);
    final canCancel = running || paused;
    final line = Container(
      constraints: const BoxConstraints(minHeight: 81),
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.outlineVariant)),
      ),
      child: Row(
        children: [
          PosterThumbnail(
            posterPath: posterPath,
            title: title,
            width: 47,
            height: 65,
            radius: 7,
          ),
          const SizedBox(width: 15),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Tooltip(
                  message: title,
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(height: 6),
                DefaultTextStyle(
                  style: TextStyle(color: c.onSurfaceVariant, fontSize: 12.5),
                  child: completed
                      ? _Completed(task: task)
                      : LayoutBuilder(
                          builder: (context, box) {
                            final status = Tooltip(
                              message: subtitle,
                              child: Text(
                                subtitle,
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                              ),
                            );
                            final rate = running && speed > 0
                                ? Text(
                                    '${bytesLabel(speed)}/s',
                                    style: TextStyle(color: color),
                                  )
                                : null;
                            final percent =
                                (running || paused) && fraction != null
                                ? Text(
                                    '${(fraction * 100).round()}%',
                                    style: TextStyle(color: color),
                                  )
                                : null;
                            if (!running && percent == null) return status;
                            final font = MediaQuery.textScalerOf(
                              context,
                            ).scale(12.5);
                            // Pick a layout before the first speed sample. Later
                            // samples should not move the user's pause target.
                            if (box.maxWidth < font * (running ? 18 : 10)) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  status,
                                  Row(
                                    children: [
                                      Expanded(
                                        child: FittedBox(
                                          alignment: Alignment.centerLeft,
                                          fit: BoxFit.scaleDown,
                                          child: rate ?? const Text(''),
                                        ),
                                      ),
                                      if (percent != null) ...[
                                        const SizedBox(width: 6),
                                        percent,
                                      ],
                                    ],
                                  ),
                                ],
                              );
                            }
                            return Row(
                              children: [
                                Expanded(child: status),
                                if (rate != null) ...[
                                  const SizedBox(width: 5),
                                  rate,
                                ],
                                if (percent != null) ...[
                                  const SizedBox(width: 5),
                                  percent,
                                ],
                              ],
                            );
                          },
                        ),
                ),
                if (running || paused) ...[
                  const SizedBox(height: 9),
                  TweenAnimationBuilder<double>(
                    duration: Cinema.motion(context),
                    curve: Curves.easeOutCubic,
                    tween: Tween(end: fraction ?? 0),
                    builder: (_, v, _) => LinearProgressIndicator(
                      value: fraction == null ? (paused ? 0 : null) : v,
                      backgroundColor: c.surfaceContainerHighest,
                      color: color,
                      borderRadius: Cinema.button,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 6),
          if (completed)
            SizedBox(
              width: 40,
              child: Icon(Icons.check, size: 20, color: color),
            )
          else ...[
            ?_buildActions(context),
          ],
        ],
      ),
    );
    if (!canCancel) return line;
    return PopupMenuButton<String>(
      tooltip: '任务操作',
      onSelected: (_) => onCancel(),
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'cancel', child: Text('取消下载')),
      ],
      child: line,
    );
  }

  Widget? _buildActions(BuildContext context) {
    final actions = <Widget>[];

    if (task.status == TaskStatus.running) {
      actions.add(
        IconButton(
          style: IconButton.styleFrom(
            backgroundColor: context.colors.surfaceContainer,
            foregroundColor: context.colors.primary,
          ),
          icon: const Icon(Icons.pause, size: 18),
          tooltip: '暂停',
          onPressed: onPause,
        ),
      );
    } else if (task.status == TaskStatus.paused) {
      actions.add(
        IconButton(
          style: IconButton.styleFrom(
            backgroundColor: context.colors.surfaceContainer,
            foregroundColor: context.colors.onSurfaceVariant,
          ),
          icon: const Icon(Icons.play_arrow, size: 18),
          tooltip: '恢复',
          onPressed: onResume,
        ),
      );
    } else if (taskCanRetry(task)) {
      actions.add(
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: '重试',
          onPressed: onRetry,
        ),
      );
    } else if (taskCanRestore(task)) {
      actions.add(
        IconButton(
          icon: const Icon(Icons.play_arrow),
          tooltip: '恢复',
          onPressed: onRestore,
        ),
      );
    }

    if (taskCanRetry(task) && onEditUrlRetry != null) {
      actions.add(
        PopupMenuButton<int>(
          key: Key('task_edit_url_menu_${task.id}'),
          icon: const Icon(Icons.more_vert),
          onSelected: (_) => onEditUrlRetry!(),
          itemBuilder: (context) => const [
            PopupMenuItem<int>(value: 0, child: Text('修改 URL 重试')),
          ],
        ),
      );
    }

    if (task.status == TaskStatus.queued ||
        task.status == TaskStatus.needsSniff) {
      actions.add(
        IconButton(
          icon: const Icon(Icons.close),
          tooltip: '取消',
          onPressed: onCancel,
        ),
      );
    }

    if (actions.isEmpty) {
      return null;
    }

    return Row(mainAxisSize: MainAxisSize.min, children: actions);
  }
}

class _Completed extends StatefulWidget {
  const _Completed({required this.task});
  final DownloadTask task;
  @override
  State<_Completed> createState() => _CompletedState();
}

class _CompletedState extends State<_Completed> {
  Future<int>? length;
  @override
  void initState() {
    super.initState();
    read();
  }

  @override
  void didUpdateWidget(_Completed old) {
    super.didUpdateWidget(old);
    if (old.task.outputPath != widget.task.outputPath) read();
  }

  void read() {
    final path = widget.task.outputPath;
    length = path == null ? null : File(path).length().catchError((_) => 0);
  }

  @override
  Widget build(BuildContext context) {
    final date = DateTime.fromMillisecondsSinceEpoch(widget.task.updatedAtMs);
    final now = DateTime.now();
    final day = DateUtils.isSameDay(now, date)
        ? '今天'
        : DateUtils.isSameDay(now.subtract(const Duration(days: 1)), date)
        ? '昨天'
        : '${date.month}/${date.day}';
    return FutureBuilder(
      future: length,
      builder: (_, snapshot) {
        final size =
            snapshot.data ??
            (usesSegments(widget.task) ? 0 : widget.task.progressBytes);
        return Text(
          '${size > 0 ? bytesLabel(size) : "已完成"}   ·   $day ${formatLogTimeShort(date)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
      },
    );
  }

  String formatLogTimeShort(DateTime date) =>
      '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
}
