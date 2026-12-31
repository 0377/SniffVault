import '../../ui/app_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_sniffing/engine/models/library_item.dart';
import '../library/media_text.dart';
import 'package:video_sniffing/features/library/widgets/poster_thumbnail.dart';
import 'package:video_sniffing/providers/library_provider.dart';

const _itemKeyPrefix = 'tv_library_item_';

class TvLibraryGrid extends ConsumerWidget {
  const TvLibraryGrid({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(shelfProvider);
    final shelf = state.value;
    if (shelf == null && state.hasError) {
      return Scaffold(
        body: Center(
          child: FilledButton.icon(
            autofocus: true,
            icon: const Icon(Icons.refresh),
            onPressed: () => ref.invalidate(shelfProvider),
            label: const Text('重新加载片库'),
          ),
        ),
      );
    }
    final items = shelf?.items;
    if (items != null && items.isEmpty) {
      return const Scaffold(body: Center(child: Text('片库为空，去「添加」粘贴 URL')));
    }

    final width = MediaQuery.sizeOf(context).width;
    final crossAxisCount = width >= 1200
        ? 4
        : width >= 800
        ? 3
        : 2;

    return Scaffold(
      body: GridView.builder(
        padding: const EdgeInsets.all(24),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: crossAxisCount,
          crossAxisSpacing: 16,
          mainAxisSpacing: 16,
          childAspectRatio: 0.72,
        ),
        itemCount: items?.length ?? crossAxisCount,
        itemBuilder: (context, index) {
          if (items == null || shelf == null) return const Card();
          final item = items[index];
          return TvLibraryGridTile(
            key: Key('$_itemKeyPrefix$index'),
            item: item,
            summary: mediaSummary(item, shelf.episodes[item.id] ?? const []),
            autofocus: index == 0,
            onSelect: () => context.push('/library/${item.id}'),
          );
        },
      ),
    );
  }
}

class TvLibraryGridTile extends StatefulWidget {
  const TvLibraryGridTile({
    super.key,
    required this.item,
    required this.onSelect,
    this.summary = '',
    this.autofocus = false,
  });

  final LibraryItem item;
  final String summary;
  final VoidCallback onSelect;
  final bool autofocus;

  @override
  State<TvLibraryGridTile> createState() => _TvLibraryGridTileState();
}

class _TvLibraryGridTileState extends State<TvLibraryGridTile> {
  bool _focused = false;

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.select ||
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.space) {
      widget.onSelect();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: widget.autofocus,
      onFocusChange: (focused) => setState(() => _focused = focused),
      onKeyEvent: _handleKey,
      child: GestureDetector(
        onTap: widget.onSelect,
        child: AnimatedScale(
          scale: _focused ? 1.045 : 1.0,
          duration: Cinema.motion(context, Cinema.hover),
          child: Card(
            shape: RoundedRectangleBorder(
              borderRadius: Cinema.poster,
              side: BorderSide(
                width: 3,
                color: _focused ? context.colors.primary : Colors.transparent,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: PosterThumbnail(
                        posterPath: widget.item.posterPath,
                        title: widget.item.title,
                        width: double.infinity,
                        height: double.infinity,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Tooltip(
                      message: widget.item.title,
                      child: Text(
                        widget.item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      widget.summary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: context.colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
