import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../engine/models/library_item_kind.dart';
import '../../../providers/library_provider.dart';
import '../../../ui/app_theme.dart';
import '../../cast/cast_actions.dart';
import '../media_text.dart';
import 'poster_thumbnail.dart';

class ResumeBanner extends ConsumerStatefulWidget {
  const ResumeBanner({super.key, required this.shelf});
  final Shelf shelf;
  @override
  ConsumerState<ResumeBanner> createState() => _ResumeBannerState();
}

class _ResumeBannerState extends ConsumerState<ResumeBanner> {
  int page = 0;
  double drag = 0;
  @override
  void didUpdateWidget(ResumeBanner old) {
    super.didUpdateWidget(old);
    if (old.shelf.recent.firstOrNull?.id !=
        widget.shelf.recent.firstOrNull?.id) {
      page = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = context.desktop;
    final shelf = widget.shelf;
    final n = math.min(3, shelf.recent.length);
    final index = page % n;
    final item = shelf.recent[index];
    final ep = shelf.current[item.id]!;
    void move(int d) => setState(() => page = (index + d) % n);
    final large = MediaQuery.textScalerOf(context).scale(14) / 14;
    final height = (wide ? 329.0 : 263.0) + math.max(0.0, large - 1) * 150;
    final style = FilledButton.styleFrom(
      backgroundColor: Colors.white,
      foregroundColor: const Color(0xff13141a),
      padding: EdgeInsets.symmetric(horizontal: wide ? 20 : 12),
      minimumSize: Size(wide ? 130 : 108, wide ? 45 : 40),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return GestureDetector(
      onHorizontalDragStart: (_) => drag = 0,
      onHorizontalDragUpdate: (d) => drag += d.delta.dx,
      onHorizontalDragEnd: (d) {
        if (drag.abs() > 32 || d.velocity.pixelsPerSecond.dx.abs() > 300) {
          move(drag < 0 ? 1 : -1);
        }
      },
      child: SizedBox(
        height: height,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(wide ? 21 : 17),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(
                color: const Color(0xff1b1c27),
                child: AnimatedSwitcher(
                  duration: Cinema.motion(context, 250),
                  layoutBuilder: (current, old) =>
                      Stack(fit: StackFit.expand, children: [...old, ?current]),
                  child: PosterThumbnail(
                    key: ValueKey(item.id),
                    posterPath: item.posterPath,
                    title: item.title,
                    width: double.infinity,
                    height: double.infinity,
                    radius: 0,
                    alignment: wide
                        ? Alignment.center
                        : const Alignment(.40, 0),
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Color(wide ? 0xb809101b : 0x700b101c),
                      Colors.transparent,
                    ],
                    stops: const [0, .85],
                  ),
                ),
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Color(0xd0090b11), Colors.transparent],
                    stops: [0, .70],
                  ),
                ),
              ),
              Positioned(
                left: wide ? 44 : 19,
                right: wide ? 185 : 16,
                bottom: wide ? 43 : 21,
                child: DefaultTextStyle(
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: wide ? 14 : 12,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.graphic_eq_rounded,
                            color: Cinema.accent,
                            size: wide ? 18 : 16,
                          ),
                          const SizedBox(width: 6),
                          const Text(
                            '上次观看',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                      SizedBox(height: wide ? 19 : 12),
                      AnimatedSwitcher(
                        duration: Cinema.motion(context),
                        layoutBuilder: (current, old) => Stack(
                          alignment: Alignment.centerLeft,
                          children: [...old, ?current],
                        ),
                        child: Column(
                          key: ValueKey(item.id),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Tooltip(
                              message: item.title,
                              child: Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Cinema.title(wide ? 54 : 32),
                              ),
                            ),
                            SizedBox(height: wide ? 13 : 10),
                            Text(
                              item.kind == LibraryItemKind.series
                                  ? [
                                      if (item.season != null)
                                        '第 ${item.season} 季',
                                      '第 ${ep.index} 集',
                                    ].join('   ·   ')
                                  : mediaSummary(item, [ep]),
                              style: TextStyle(
                                fontSize: wide ? 15 : 13,
                                letterSpacing: 1,
                              ),
                            ),
                            SizedBox(height: wide ? 20 : 14),
                            Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 13,
                              runSpacing: 8,
                              children: [
                                if (ep.fraction != null)
                                  SizedBox(
                                    width: wide ? 186 : 120,
                                    child: LinearProgressIndicator(
                                      value: ep.fraction,
                                      backgroundColor: Colors.white30,
                                      color: Cinema.accent,
                                      borderRadius: Cinema.button,
                                    ),
                                  ),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    ep.timeLabel,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      SizedBox(height: wide ? 26 : 19),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          children: [
                            PressFeedback(
                              child: FilledButton.icon(
                                style: style,
                                onPressed: () => context.push('/play/${ep.id}'),
                                icon: const Icon(
                                  Icons.play_arrow_rounded,
                                  size: 23,
                                ),
                                label: const Text(
                                  '继续播放',
                                  style: TextStyle(fontWeight: FontWeight.w700),
                                ),
                              ),
                            ),
                            SizedBox(width: wide ? 12 : 9),
                            PressFeedback(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  shape: RoundedRectangleBorder(
                                    borderRadius: Cinema.button,
                                  ),
                                  foregroundColor: Colors.white,
                                  backgroundColor: Colors.white12,
                                  side: const BorderSide(color: Colors.white24),
                                  minimumSize: Size(
                                    wide ? 94 : 84,
                                    wide ? 45 : 40,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: () =>
                                    requestCast(context, ref, ep.id),
                                icon: const Icon(Icons.cast, size: 18),
                                label: const Text(
                                  '投送',
                                  style: TextStyle(fontWeight: FontWeight.w600),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (n > 1)
                Positioned(
                  right: wide ? 25 : 16,
                  bottom: wide ? 24 : 37,
                  child: Row(
                    children: [
                      if (wide || MediaQuery.sizeOf(context).width >= 340)
                        for (int i = 0; i < n; i++)
                          AnimatedContainer(
                            duration: Cinema.motion(context),
                            width: i == index
                                ? (wide ? 19 : 14)
                                : (wide ? 6 : 5),
                            height: wide ? 6 : 5,
                            margin: const EdgeInsets.only(left: 5),
                            decoration: BoxDecoration(
                              color: i == index ? Colors.white : Colors.white38,
                              borderRadius: Cinema.button,
                            ),
                          ),
                      if (wide) ...[
                        const SizedBox(width: 14),
                        for (final d in [-1, 1])
                          IconButton.filledTonal(
                            tooltip: d < 0 ? '上一部' : '下一部',
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.black38,
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Colors.white24),
                            ),
                            onPressed: () => move(d),
                            icon: Icon(
                              d < 0 ? Icons.chevron_left : Icons.chevron_right,
                              size: 20,
                            ),
                          ),
                      ],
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
