import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../engine/models/library_item.dart';
import '../../providers/library_provider.dart';
import '../../ui/app_theme.dart';
import '../cast/cast_actions.dart';
import 'media_text.dart';
import 'widgets/library_card.dart';
import 'widgets/resume_banner.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});
  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final search = TextEditingController();
  final scroll = ScrollController();
  Timer? timer;
  String query = '', order = '最近添加';
  bool list = false, searching = false;
  Shelf? cached;
  List<LibraryItem> results = [];
  void change(VoidCallback fn) {
    if (scroll.hasClients) scroll.jumpTo(0);
    setState(() {
      cached = null;
      fn();
    });
  }

  void filter(String text) {
    timer?.cancel();
    void apply() => change(() => query = text.trim().toLowerCase());
    if (text.isEmpty) {
      apply();
    } else {
      timer = Timer(const Duration(milliseconds: 180), apply);
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    search.dispose();
    scroll.dispose();
    super.dispose();
  }

  Widget field(bool wide) => SizedBox(
    height: 44,
    child: TextField(
      key: const Key('library_search'),
      controller: search,
      autofocus: !wide,
      onChanged: filter,
      decoration: InputDecoration(
        hintText: '搜索片库',
        prefixIcon: const Icon(Icons.search, size: 21),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 11),
        suffixIcon: ValueListenableBuilder(
          valueListenable: search,
          builder: (_, value, _) => value.text.isEmpty
              ? const SizedBox.shrink()
              : IconButton(
                  tooltip: '清空搜索',
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    search.clear();
                    filter('');
                  },
                ),
        ),
      ),
      style: const TextStyle(fontSize: 14),
    ),
  );
  Widget header(bool wide) => SizedBox(
    height: wide ? 100 : 69,
    child: Row(
      children: [
        if (!wide && searching) ...[
          Expanded(child: field(false)),
          IconButton(
            onPressed: () {
              search.clear();
              filter('');
              setState(() => searching = false);
            },
            icon: const Icon(Icons.close),
          ),
        ] else ...[
          Expanded(
            child: Text(
              '我的片库',
              style: Cinema.heading(wide),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (wide) ...[
            SizedBox(width: 240, child: field(true)),
            const SizedBox(width: 17),
            PressFeedback(
              child: FilledButton.icon(
                onPressed: () => context.go('/add'),
                icon: const Icon(Icons.add, size: 21),
                label: const Text(
                  '添加视频',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  minimumSize: const Size(116, 42),
                ),
              ),
            ),
          ] else
            IconButton(
              tooltip: '搜索片库',
              onPressed: () => setState(() => searching = true),
              icon: const Icon(Icons.search_rounded, size: 26),
            ),
        ],
      ],
    ),
  );
  Widget toolbar(bool wide) {
    final c = context.colors;
    final compact =
        !wide &&
        MediaQuery.textScalerOf(context).scale(14) * 13 >
            MediaQuery.sizeOf(context).width - 48;
    return Row(
      children: [
        Text('全部影片', style: Cinema.section(wide)),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            '${results.length}',
            style: TextStyle(color: c.onSurfaceVariant, fontSize: 14),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        PopupMenuButton<String>(
          tooltip: '排序',
          onSelected: (v) => change(() => order = v),
          itemBuilder: (_) => [
            for (final v in ['最近添加', '名称', '最近观看'])
              PopupMenuItem(value: v, child: Text(v)),
          ],
          child: compact
              ? const SizedBox.square(dimension: 48, child: Icon(Icons.sort))
              : SizedBox(
                  height: 44,
                  child: Row(
                    children: [
                      const Icon(Icons.sort, size: 18),
                      const SizedBox(width: 7),
                      Text(order, style: TextStyle(fontSize: wide ? 14 : 13)),
                      const SizedBox(width: 5),
                      const Icon(Icons.expand_more, size: 16),
                    ],
                  ),
                ),
        ),
        if (wide) ...[
          const SizedBox(width: 22),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              borderRadius: Cinema.button,
              color: c.surfaceContainer,
            ),
            child: Row(
              children: [
                for (final isList in [false, true])
                  IconButton(
                    tooltip: isList ? '列表视图' : '网格视图',
                    style: IconButton.styleFrom(
                      backgroundColor: isList == list
                          ? c.surfaceContainerHighest
                          : null,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      minimumSize: const Size(38, 30),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: Icon(
                      isList
                          ? Icons.format_list_bulleted
                          : Icons.grid_view_rounded,
                      size: 17,
                    ),
                    onPressed: () => change(() => list = isList),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Future<void> menu(Shelf data, LibraryItem item, Offset at) async {
    final ep = data.current[item.id] ?? data.episodes[item.id]?.firstOrNull;
    final rect = RelativeRect.fromSize(
      at & Size.zero,
      Overlay.of(context, rootOverlay: true).context.size!,
    );
    final action = await showMenu<String>(
      context: context,
      position: rect,
      items: [
        const PopupMenuItem(value: 'open', child: Text('查看详情')),
        if (ep != null) ...[
          const PopupMenuItem(value: 'play', child: Text('播放')),
          const PopupMenuItem(value: 'cast', child: Text('投送')),
        ],
      ],
    );
    if (!mounted) return;
    if (action == 'open') context.push('/library/${item.id}');
    if (action == 'play') context.push('/play/${ep!.id}');
    if (action == 'cast') requestCast(context, ref, ep!.id);
  }

  @override
  Widget build(BuildContext context) {
    final wide = context.desktop;
    final async = ref.watch(shelfProvider);
    final data = async.value;
    if (data == null) {
      return Scaffold(
        body: SafeArea(
          child: async.hasError
              ? Center(
                  child: FilledButton(
                    onPressed: () => ref.invalidate(shelfProvider),
                    child: const Text('片库加载失败，重试'),
                  ),
                )
              : GridView.count(
                  crossAxisCount: wide ? 6 : 3,
                  padding: const EdgeInsets.all(20),
                  childAspectRatio: .66,
                  children: List.generate(
                    6,
                    (_) => Card(color: context.colors.surfaceContainer),
                  ),
                ),
        ),
      );
    }
    if (cached != data) {
      cached = data;
      results = query.isEmpty && order == '最近添加'
          ? data.items
          : data.items
                .where(
                  (i) => query.isEmpty || i.title.toLowerCase().contains(query),
                )
                .toList();
      if (order == '名称') results.sort((a, b) => a.title.compareTo(b.title));
      if (order == '最近观看') results.sort(data.compareRecent);
    }
    final showRecent = query.isEmpty && data.recent.isNotEmpty;
    final margin = wide ? Cinema.gutter : Cinema.inset;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: margin),
          child: LayoutBuilder(
            builder: (context, b) {
              final gap = wide ? 20.0 : 11.0;
              final columns = ((b.maxWidth + gap) / (wide ? 195 : 126))
                  .round()
                  .clamp(b.maxWidth < 275 ? 2 : 3, 10);
              final w = (b.maxWidth - gap * (columns - 1)) / columns;
              final asList = list && wide;
              Widget card(BuildContext c, int i) {
                final item = results[i];
                return LibraryCard(
                  key: ValueKey(item.id),
                  item: item,
                  summary: mediaSummary(
                    item,
                    data.episodes[item.id] ?? const [],
                  ),
                  progress: data.current[item.id]?.fraction,
                  list: asList,
                  onTap: () => context.push('/library/${item.id}'),
                  onMenu: (at) => menu(data, item, at),
                );
              }

              return CustomScrollView(
                key: const Key('library_list'),
                controller: scroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  SliverToBoxAdapter(child: header(wide)),
                  if (showRecent)
                    SliverToBoxAdapter(child: ResumeBanner(shelf: data)),
                  if (data.items.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.only(
                          top: showRecent ? (wide ? 32 : 18) : 0,
                          bottom: wide ? 18 : 8,
                        ),
                        child: toolbar(wide),
                      ),
                    ),
                  if (results.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            query.isEmpty
                                ? Icons.video_library_outlined
                                : Icons.search_off,
                            size: 52,
                            color: context.colors.primary,
                          ),
                          const SizedBox(height: 18),
                          Text(query.isEmpty ? '片库为空，去「添加」粘贴 URL' : '没有匹配的影片'),
                          const SizedBox(height: 16),
                          if (query.isEmpty && !wide)
                            FilledButton.icon(
                              onPressed: () => context.go('/add'),
                              icon: const Icon(Icons.add),
                              label: const Text('添加视频'),
                            ),
                        ],
                      ),
                    )
                  else if (asList)
                    SliverFixedExtentList(
                      itemExtent: 100,
                      delegate: SliverChildBuilderDelegate(
                        card,
                        childCount: results.length,
                      ),
                    )
                  else
                    SliverGrid(
                      delegate: SliverChildBuilderDelegate(
                        card,
                        childCount: results.length,
                      ),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        crossAxisSpacing: gap,
                        mainAxisSpacing: wide ? 54 : 21,
                        mainAxisExtent:
                            w * 1.5 +
                            (wide ? 59 : 49) *
                                MediaQuery.textScalerOf(context).scale(14) /
                                14,
                      ),
                    ),
                  const SliverToBoxAdapter(child: SizedBox(height: 32)),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
