import 'package:material_ui/material_ui.dart';
import 'package:video_sniffing/engine/models/library_episode.dart';

import '../../../ui/app_theme.dart';
import '../media_text.dart';

class EpisodeTile extends StatelessWidget {
  const EpisodeTile({
    super.key,
    required this.episode,
    required this.onTap,
    this.onCast,
    this.series,
    this.current = false,
    this.onRename,
    this.onDelete,
  });

  final LibraryEpisode episode;
  final VoidCallback onTap;
  final VoidCallback? onCast;
  final VoidCallback? onRename;
  final VoidCallback? onDelete;

  final String? series;
  final bool current;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final active = current && !episode.finished;
    final color = active ? c.primary : c.onSurfaceVariant;
    final title = episodeLabel(episode.index, episode.title, series: series);
    return Material(
      borderRadius: Cinema.poster,
      color: active ? Cinema.selected : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: Cinema.poster,
        child: Container(
          constraints: const BoxConstraints(minHeight: 67),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: c.outlineVariant)),
          ),
          padding: const EdgeInsets.only(left: 9),
          child: Row(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: active ? Cinema.selected : c.surfaceContainer,
                child: Icon(
                  active
                      ? Icons.graphic_eq
                      : episode.finished
                      ? Icons.check
                      : Icons.play_arrow_rounded,
                  color: color,
                  size: 18,
                ),
              ),
              const SizedBox(width: 17),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Tooltip(
                      message: title,
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: active ? color : c.onSurface,
                        ),
                      ),
                    ),
                    if (episode.statusText.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        episode.statusText,
                        style: TextStyle(fontSize: 12, color: color),
                      ),
                    ],
                  ],
                ),
              ),
              if (onRename != null || onCast != null || onDelete != null)
                PopupMenuButton<String>(
                  key: Key('episode_menu_${episode.id}'),
                  icon: Icon(Icons.more_horiz, color: c.onSurfaceVariant),
                  onSelected: (action) => switch (action) {
                    'rename' => onRename?.call(),
                    'cast' => onCast?.call(),
                    _ => onDelete?.call(),
                  },
                  itemBuilder: (_) => [
                    if (onCast != null)
                      PopupMenuItem(
                        key: Key('cast_episode_${episode.id}'),
                        value: 'cast',
                        child: const Text('投送'),
                      ),
                    if (onRename != null)
                      const PopupMenuItem(value: 'rename', child: Text('重命名')),
                    if (onDelete != null)
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('删除此分集'),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
