import '../../providers/device_profile.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_sniffing/engine/engine_host.dart';
import 'package:video_sniffing/engine/models/library_episode.dart';
import 'package:video_sniffing/engine/models/library_item.dart';
import 'package:video_sniffing/engine/models/library_item_kind.dart';
import 'package:video_sniffing/ui/error_presenter.dart';
import 'package:video_sniffing/features/cast/cast_actions.dart';
import 'package:video_sniffing/features/library/merge_candidates.dart';
import 'package:video_sniffing/features/library/widgets/confirm_delete_dialog.dart';
import 'package:video_sniffing/features/library/widgets/confirm_merge_dialog.dart';
import 'package:video_sniffing/features/library/widgets/episode_tile.dart';
import 'package:video_sniffing/features/library/widgets/merge_target_picker_sheet.dart';
import 'package:video_sniffing/features/library/widgets/poster_thumbnail.dart';
import 'package:video_sniffing/features/library/widgets/rename_dialog.dart';
import 'package:video_sniffing/providers/engine_host_provider.dart';
import 'package:video_sniffing/providers/library_provider.dart';

import '../../ui/app_theme.dart';
import '../../providers/engine_repository.dart';
import 'media_text.dart';

class LibraryDetailScreen extends ConsumerStatefulWidget {
  const LibraryDetailScreen({super.key, required this.itemId});
  final String itemId;
  @override
  ConsumerState<LibraryDetailScreen> createState() => _DetailState();
}

class _DetailState extends ConsumerState<LibraryDetailScreen> {
  bool reversed = false;
  @override
  Widget build(BuildContext context) {
    final items = ref.watch(libraryProvider);
    final result = ref.watch(shelfProvider);
    final data = result.valueOrNull;
    if (data == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: result.hasError
              ? FilledButton(
                  onPressed: () => ref.invalidate(shelfProvider),
                  child: const Text('重新加载'),
                )
              : const CircularProgressIndicator(),
        ),
      );
    }
    final item = data.byId[widget.itemId];
    if (item == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('影片已移除')),
      );
    }
    final episodes = data.episodes[item.id] ?? const <LibraryEpisode>[];
    final current = data.current[item.id];
    final ep = current ?? episodes.firstOrNull;
    final series = item.kind == LibraryItemKind.series;
    final tv = ref.watch(isTelevisionProvider).valueOrNull == true;
    final wide = context.desktop;
    final bg = context.colors.surface;
    final margin = wide ? Cinema.gutter : 20.0;
    final height = MediaQuery.sizeOf(context).height;
    final coverHeight = wide
        ? height.clamp(640, 1000) * .39
        : height.clamp(665, 890) * .358;
    final canManage = series && episodes.length > 1;
    final label = series
        ? '${current == null ? '播放' : '继续播放'}第 ${ep?.index} 集'
        : '播放';
    final iconStyle = IconButton.styleFrom(
      backgroundColor: Colors.black38,
      foregroundColor: Colors.white,
      minimumSize: const Size.square(36),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.contextMenu): () =>
            _confirmDeleteItem(context, ref, item, episodes),
      },
      child: Focus(
        autofocus: !tv,
        child: Scaffold(
          body: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: SizedBox(
                  height: coverHeight,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      PosterThumbnail(
                        posterPath: item.posterPath,
                        title: item.title,
                        width: double.infinity,
                        height: double.infinity,
                        radius: 0,
                        alignment: wide
                            ? Alignment.center
                            : const Alignment(.54, 0),
                      ).detailHero('cover-${item.id}'),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.transparent,
                              bg.withValues(alpha: .24),
                              bg,
                            ],
                            stops: const [.24, .48, 1],
                          ),
                        ),
                      ),
                      Positioned(
                        left: margin - 4,
                        right: margin - 4,
                        top: MediaQuery.paddingOf(context).top + 5,
                        child: Row(
                          children: [
                            IconButton(
                              style: iconStyle,
                              tooltip: '返回',
                              onPressed: () => Navigator.maybePop(context),
                              icon: const Icon(Icons.chevron_left),
                            ),
                            const Spacer(),
                            PopupMenuButton<String>(
                              style: iconStyle,
                              icon: const Icon(Icons.more_horiz),
                              key: const Key('library_detail_menu'),
                              onSelected: (v) => _onMenuSelected(
                                context,
                                ref,
                                v,
                                item,
                                episodes,
                              ),
                              itemBuilder: (_) => _detailMenuItems(item, items),
                            ),
                          ],
                        ),
                      ),
                      Positioned(
                        left: margin,
                        right: margin,
                        bottom: 22,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Tooltip(
                              message: item.title,
                              child: Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Cinema.title(
                                  wide ? 46 : 34,
                                ).copyWith(color: context.colors.onSurface),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              mediaSummary(item, episodes, detail: true),
                              style: TextStyle(
                                color: context.colors.onSurface.withValues(
                                  alpha: .85,
                                ),
                                fontSize: 14,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    margin,
                    wide ? 12 : 8,
                    margin,
                    20,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 470),
                      child: ep == null
                          ? const Text('暂无分集')
                          : Row(
                              children: [
                                Expanded(
                                  child: PressFeedback(
                                    child: FilledButton.icon(
                                      autofocus: tv,
                                      style: FilledButton.styleFrom(
                                        minimumSize: const Size(44, 46),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 9,
                                        ),
                                      ),
                                      onPressed: () =>
                                          context.push('/play/${ep.id}'),
                                      icon: const Icon(
                                        Icons.play_arrow_rounded,
                                        size: 22,
                                      ),
                                      label: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          label,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 9),
                                if (!tv && ep.filePath.isNotEmpty)
                                  FilledButton.tonalIcon(
                                    key: const Key('library_detail_cast'),
                                    style: FilledButton.styleFrom(
                                      backgroundColor:
                                          context.colors.surfaceContainerHigh,
                                      foregroundColor: context.colors.onSurface,
                                      minimumSize: const Size(95, 46),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 13,
                                      ),
                                    ),
                                    onPressed: () =>
                                        requestCast(context, ref, ep.id),
                                    icon: const Icon(Icons.cast),
                                    label: const Text('投送'),
                                  ),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
              if (series) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: margin),
                    child: Row(
                      children: [
                        Text('分集', style: Cinema.section(wide)),
                        const Spacer(),
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            foregroundColor: context.colors.onSurfaceVariant,
                          ),
                          onPressed: () => setState(() => reversed = !reversed),
                          icon: const Icon(Icons.sort, size: 17),
                          label: Text(reversed ? '倒序' : '正序'),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    margin - 6,
                    2,
                    margin - 6,
                    MediaQuery.paddingOf(context).bottom + 18,
                  ),
                  sliver: SliverList.builder(
                    itemCount: episodes.length,
                    itemBuilder: (context, index) {
                      final e =
                          episodes[reversed
                              ? episodes.length - 1 - index
                              : index];
                      return EpisodeTile(
                        key: ValueKey(e.id),
                        episode: e,
                        series: item.title,
                        current: e.id == current?.id,
                        onTap: () => context.push('/play/${e.id}'),
                        onCast: tv || e.filePath.isEmpty
                            ? null
                            : () => requestCast(context, ref, e.id),
                        onRename: canManage
                            ? () => _renameEpisode(context, ref, e)
                            : null,
                        onDelete: canManage
                            ? () => _confirmDeleteEpisode(context, ref, e)
                            : null,
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

List<PopupMenuEntry<String>> _detailMenuItems(
  LibraryItem item,
  List<LibraryItem> allItems,
) {
  final candidates = mergeCandidatesFor(item, allItems);
  final hasPoster = item.posterPath != null && item.posterPath!.isNotEmpty;
  return [
    PopupMenuItem(
      value: 'refresh_poster',
      key: const Key('library_poster_refresh_menu'),
      child: Text(hasPoster ? '刷新封面' : '抓取封面'),
    ),
    const PopupMenuItem(value: 'rename', child: Text('重命名')),
    if (candidates.isNotEmpty)
      const PopupMenuItem(value: 'merge', child: Text('合并到…')),
    const PopupMenuItem(value: 'delete', child: Text('删除')),
  ];
}

Future<void> _onMenuSelected(
  BuildContext context,
  WidgetRef ref,
  String value,
  LibraryItem item,
  List<LibraryEpisode> episodes,
) async {
  if (value == 'refresh_poster') {
    await _refreshPoster(context, ref, item);
  } else if (value == 'rename') {
    await _renameItem(context, ref, item);
  } else if (value == 'merge') {
    await _mergeItem(context, ref, item, episodes);
  } else if (value == 'delete') {
    await _confirmDeleteItem(context, ref, item, episodes);
  }
}

Future<void> _refreshPoster(
  BuildContext context,
  WidgetRef ref,
  LibraryItem item,
) async {
  final repo = ref.read(engineRepositoryProvider);
  final hadPoster = item.posterPath != null && item.posterPath!.isNotEmpty;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(
      canPop: false,
      child: Center(child: CircularProgressIndicator()),
    ),
  );
  try {
    final updated = await repo.runOffThread(
      (r) => r.refreshLibraryPoster(item.id),
    );
    if (!context.mounted) return;
    PosterThumbnail.refreshed(updated.posterPath);
    ref.invalidate(shelfProvider);
    ref.invalidate(libraryProvider);
    Navigator.of(context, rootNavigator: true).pop();
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(hadPoster ? '封面已刷新' : '封面已抓取')));
  } on EngineException catch (e) {
    if (context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    final message = presentEngineError(e);
    if (message != null && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }
}

Future<void> _mergeItem(
  BuildContext context,
  WidgetRef ref,
  LibraryItem item,
  List<LibraryEpisode> episodes,
) async {
  final candidates = mergeCandidatesFor(item, ref.read(libraryProvider));
  if (candidates.isEmpty) {
    return;
  }

  final target = await showMergeTargetPicker(context, candidates: candidates);
  if (!context.mounted || target == null) {
    return;
  }

  final result = await showConfirmMergeDialogResult(
    context,
    targetTitle: target.title,
    episodeCount: episodes.length,
  );
  if (!context.mounted || result == null || !result.confirmed) {
    return;
  }

  final repo = ref.read(engineRepositoryProvider);
  try {
    await repo.runOffThread(
      (r) => r.mergeLibraryItems(
        item.id,
        target.id,
        deleteOrphanFiles: result.deleteOrphanFiles,
      ),
    );
    if (!context.mounted) return;
    ref.invalidate(shelfProvider);
    ref.invalidate(libraryProvider);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('已合并')));
    context.go('/library/${target.id}');
  } on EngineException catch (e) {
    final message = presentEngineError(e);
    if (message != null && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }
}

Future<void> _renameItem(
  BuildContext context,
  WidgetRef ref,
  LibraryItem item,
) async {
  final newTitle = await showRenameDialogResult(
    context,
    initialTitle: item.title,
  );
  if (!context.mounted || newTitle == null) {
    return;
  }

  final repo = ref.read(engineRepositoryProvider);
  try {
    await repo.runOffThread((r) => r.renameLibraryItem(item.id, newTitle));
    if (!context.mounted) return;
    ref.invalidate(shelfProvider);
    ref.invalidate(libraryProvider);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('已重命名')));
  } on EngineException catch (e) {
    final message = presentEngineError(e);
    if (message != null && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }
}

Future<void> _renameEpisode(
  BuildContext context,
  WidgetRef ref,
  LibraryEpisode episode,
) async {
  final newTitle = await showRenameDialogResult(
    context,
    initialTitle: episode.title,
  );
  if (!context.mounted || newTitle == null) {
    return;
  }

  final repo = ref.read(engineRepositoryProvider);
  try {
    await repo.runOffThread((r) => r.renameEpisode(episode.id, newTitle));
    if (!context.mounted) return;
    ref.invalidate(shelfProvider);
    ref.invalidate(libraryProvider);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('已重命名')));
  } on EngineException catch (e) {
    final message = presentEngineError(e);
    if (message != null && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }
}

Future<void> _confirmDeleteItem(
  BuildContext context,
  WidgetRef ref,
  LibraryItem item,
  List<LibraryEpisode> episodes,
) async {
  final message = item.kind == LibraryItemKind.series
      ? '将删除 ${episodes.length} 个分集'
      : '将删除 1 个文件';
  final result = await showConfirmDeleteDialogResult(
    context,
    title: '删除「${item.title}」？',
    message: message,
  );
  if (!context.mounted || result == null || !result.confirmed) {
    return;
  }

  final repo = ref.read(engineRepositoryProvider);
  try {
    await repo.runOffThread(
      (r) => r.removeLibraryItem(item.id, deleteFiles: result.deleteFiles),
    );
    if (!context.mounted) return;
    ref.invalidate(shelfProvider);
    ref.invalidate(libraryProvider);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('已删除')));
    context.pop();
  } on EngineException catch (e) {
    final message = presentEngineError(e);
    if (message != null && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }
}

Future<void> _confirmDeleteEpisode(
  BuildContext context,
  WidgetRef ref,
  LibraryEpisode episode,
) async {
  final result = await showConfirmDeleteDialogResult(
    context,
    title: '删除「${episodeLabel(episode.index, episode.title)}」？',
    message: '将删除 1 个文件',
  );
  if (!context.mounted || result == null || !result.confirmed) {
    return;
  }

  final repo = ref.read(engineRepositoryProvider);
  try {
    await repo.runOffThread(
      (r) => r.removeEpisode(episode.id, deleteFiles: result.deleteFiles),
    );
    if (!context.mounted) return;
    ref.invalidate(shelfProvider);
    ref.invalidate(libraryProvider);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('已删除')));
  } on EngineException catch (e) {
    final message = presentEngineError(e);
    if (message != null && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }
}
