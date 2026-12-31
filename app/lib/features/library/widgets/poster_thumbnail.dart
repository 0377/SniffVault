import 'dart:io';
import 'package:material_ui/material_ui.dart';
import '../../../ui/app_theme.dart';

// Refresh can overwrite a poster in place. Keep decoded variants separate
// after a manual refresh without stat() calls for every visible tile.
class _PosterFile extends FileImage {
  _PosterFile(String path)
    : version = _revisions[path] ?? _epoch,
      super(File(path));
  static final _revisions = <String, Object>{};
  static Object _epoch = Object();
  final Object version;
  @override
  bool operator ==(Object other) =>
      other is _PosterFile &&
      other.version == version &&
      other.file.path == file.path;
  @override
  int get hashCode => Object.hash(file.path, version);
}

class PosterThumbnail extends StatelessWidget {
  static void refreshed(String? path) {
    if (path == null) return;
    if (_PosterFile._revisions.length >= 512) {
      _PosterFile._revisions.clear();
      _PosterFile._epoch = Object();
    }
    _PosterFile._revisions[path] = Object();
  }

  const PosterThumbnail({
    super.key,
    this.posterPath,
    required this.title,
    required this.width,
    required this.height,
    this.radius = 12,
    this.alignment = Alignment.center,
  });
  final String? posterPath;
  final String title;
  final double width, height, radius;
  final Alignment alignment;
  // Lock decoding to the endpoints. The Hero changes layout every frame,
  // but the image cache should only ever see a thumbnail and a backdrop.
  Widget detailHero(String tag) => Hero(
    tag: tag,
    flightShuttleBuilder: (context, _, direction, from, to) {
      final push = direction == HeroFlightDirection.push;
      final detail = (push ? to : from).findRenderObject() as RenderBox?;
      final card = (push ? from : to).findRenderObject() as RenderBox?;
      if (detail == null || !detail.hasSize || detail.size.isEmpty) return this;
      final preview = card != null && card.hasSize ? card.size : null;
      return _content(context, detail.size, preview: preview);
    },
    child: this,
  );

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: _clip(
      posterPath?.isNotEmpty == true
          ? LayoutBuilder(builder: (context, b) => _content(context, b.biggest))
          : _placeholder(context),
    ),
  );

  Widget _placeholder(BuildContext context) {
    final c = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(Cinema.selected, c.surfaceContainerHigh),
            c.surfaceContainer,
          ],
        ),
      ),
      child: Center(
        child: Text(
          title.trim().characters.firstOrNull ?? '?',
          style: TextStyle(
            color: c.primary.withValues(alpha: .55),
            fontSize: width < 80 ? 18 : 32,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, Size size, {Size? preview}) {
    final path = posterPath;
    if (path == null || path.isEmpty) return _placeholder(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    ImageProvider provider(Size box) {
      final target = (box.width * dpr / 32).ceil() * 32;
      final h = (box.height * dpr / 32).ceil() * 32;
      final backdrop = box.width > box.height;
      return ResizeImage(
        _PosterFile(path),
        policy: ResizeImagePolicy.fit,
        width: backdrop
            ? (h * 4).clamp(target.clamp(64, 2048), 2048)
            : (h * 3).clamp(64, 1152),
        height: backdrop
            ? (target * 1.5).ceil().clamp(384, 1800)
            : h.clamp(64, 1152),
      );
    }

    Widget fallback() => preview == null || preview.isEmpty
        ? _placeholder(context)
        : Image(
            image: provider(preview),
            fit: BoxFit.cover,
            alignment: alignment,
            filterQuality: FilterQuality.low,
            errorBuilder: (_, _, _) => _placeholder(context),
          );
    return Image(
      image: provider(size),
      fit: BoxFit.cover,
      alignment: alignment,
      filterQuality: FilterQuality.low,
      frameBuilder: (context, child, frame, sync) {
        if (frame == null) return fallback();
        if (sync || preview != null) return child;
        return TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: Cinema.motion(context, 180),
          builder: (_, v, content) => Opacity(opacity: v, child: content),
          child: child,
        );
      },
      errorBuilder: (_, _, _) => fallback(),
    );
  }

  Widget _clip(Widget child) => radius == 0
      ? child
      : ClipRRect(borderRadius: BorderRadius.circular(radius), child: child);
}
