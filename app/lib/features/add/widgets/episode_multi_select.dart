import '../../library/media_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_sniffing/engine/models/resolve_types.dart';

class EpisodeMultiSelect extends StatefulWidget {
  const EpisodeMultiSelect({
    super.key,
    required this.header,
    required this.episodeList,
    required this.onSelectionChanged,
  });

  final Widget header;
  final EpisodeList episodeList;
  final ValueChanged<List<Episode>> onSelectionChanged;

  @override
  State<EpisodeMultiSelect> createState() => _EpisodeMultiSelectState();
}

class _EpisodeMultiSelectState extends State<EpisodeMultiSelect> {
  late Set<int> _selectedIndices;

  @override
  void initState() {
    super.initState();
    _selectedIndices = widget.episodeList.episodes.map((e) => e.index).toSet();
    WidgetsBinding.instance.addPostFrameCallback((_) => _notifySelection());
  }

  void _notifySelection() {
    if (!mounted) return;
    final selected = widget.episodeList.episodes
        .where((episode) => _selectedIndices.contains(episode.index))
        .toList();
    widget.onSelectionChanged(selected);
  }

  void _toggle(int index, bool? checked) {
    setState(() {
      if (checked == true) {
        _selectedIndices.add(index);
      } else {
        _selectedIndices.remove(index);
      }
    });
    _notifySelection();
  }

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverToBoxAdapter(child: widget.header),
        SliverToBoxAdapter(
          child: Row(
            children: [
              const Expanded(child: Text('选择分集')),
              Text(
                '${_selectedIndices.length}/${widget.episodeList.episodes.length}',
              ),
              TextButton(
                onPressed: () {
                  setState(
                    () => _selectedIndices =
                        _selectedIndices.length ==
                            widget.episodeList.episodes.length
                        ? <int>{}
                        : widget.episodeList.episodes
                              .map((e) => e.index)
                              .toSet(),
                  );
                  _notifySelection();
                },
                child: Text(
                  _selectedIndices.length == widget.episodeList.episodes.length
                      ? '取消全选'
                      : '全选',
                ),
              ),
            ],
          ),
        ),
        SliverList.builder(
          itemCount: widget.episodeList.episodes.length,
          itemBuilder: (context, i) {
            final episode = widget.episodeList.episodes[i];
            return CheckboxListTile(
              title: Text(
                episodeLabel(
                  episode.index,
                  episode.title,
                  series: widget.episodeList.title,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              value: _selectedIndices.contains(episode.index),
              onChanged: (checked) => _toggle(episode.index, checked),
            );
          },
        ),
      ],
    );
  }
}
