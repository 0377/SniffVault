import 'package:material_ui/material_ui.dart';
import '../../../engine/models/library_item.dart';
import '../../../ui/app_theme.dart';
import 'poster_thumbnail.dart';

class LibraryCard extends StatelessWidget {
  const LibraryCard({
    super.key,
    required this.item,
    required this.onTap,
    this.summary = '',
    this.progress,
    this.list = false,
    this.onMenu,
  });
  final LibraryItem item;
  final VoidCallback onTap;
  final String summary;
  final double? progress;
  final bool list;
  final ValueChanged<Offset>? onMenu;
  @override
  Widget build(BuildContext context) {
    final wide = context.desktop;
    final caption = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: item.title,
          child: Text(
            item.title,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: wide ? 16 : 14,
              height: 1.35,
            ),
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
        ),
        if (summary.isNotEmpty) ...[
          SizedBox(height: wide ? 5 : 4),
          Text(
            summary,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: context.colors.onSurfaceVariant,
              fontSize: wide ? 13 : 11,
            ),
          ),
        ],
      ],
    );
    final cover = Hero(
      tag: 'cover-${item.id}',
      child: ClipRRect(
        borderRadius: Cinema.poster,
        child: Stack(
          fit: StackFit.expand,
          children: [
            PosterThumbnail(
              posterPath: item.posterPath,
              title: item.title,
              width: double.infinity,
              height: double.infinity,
              radius: 0,
            ),
            if ((progress ?? 0) > 0)
              Align(
                alignment: Alignment.bottomCenter,
                child: LinearProgressIndicator(
                  value: progress,
                  color: Cinema.accent,
                  backgroundColor: Colors.white30,
                  minHeight: wide ? 4 : 3,
                  borderRadius: Cinema.button,
                ),
              ),
          ],
        ),
      ),
    );
    return GestureDetector(
      onSecondaryTapUp: (d) => onMenu?.call(d.globalPosition),
      onLongPressStart: (d) => onMenu?.call(d.globalPosition),
      child: PressFeedback(
        zoom: !list,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: Cinema.poster,
            onTap: onTap,
            child: list
                ? Row(
                    children: [
                      SizedBox(width: 56, height: 84, child: cover),
                      const SizedBox(width: 16),
                      Expanded(child: caption),
                      const Icon(Icons.chevron_right),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: cover),
                      SizedBox(height: wide ? 14 : 9),
                      caption,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
