import '../../engine/models/library_episode.dart';
import '../../engine/models/library_item.dart';
import '../../engine/models/library_item_kind.dart';

String clockText(int ms) {
  final d = Duration(milliseconds: ms);
  String two(int v) => v.toString().padLeft(2, '0');
  return [
    if (d.inHours > 0) d.inHours.toString(),
    two(d.inMinutes % 60),
    two(d.inSeconds % 60),
  ].join(':');
}

String mediaSummary(
  LibraryItem item,
  List<LibraryEpisode> episodes, {
  bool detail = false,
}) {
  if (item.kind == LibraryItemKind.series) {
    return [
      if (item.season != null) '第 ${item.season} 季',
      '${detail ? '已缓存 ' : ''}${episodes.length} 集',
    ].join(' · ');
  }
  final d = Duration(milliseconds: episodes.firstOrNull?.durationMs ?? 0);
  if (d.inMinutes < 1) {
    return d.inSeconds == 0 ? '' : clockText(d.inMilliseconds);
  }
  return [
    if (d.inHours > 0) '${d.inHours} 小时',
    '${(d.inMinutes % 60).toString().padLeft(d.inHours > 0 ? 2 : 1, '0')} 分',
  ].join(' ');
}

String episodeLabel(int index, String raw, {String? series}) {
  final prefix = '第 $index 集';
  final title = raw.trim();
  if (title == series ||
      RegExp(
        r'https?://|[/\\]|\.(mp4|mkv|ts|m3u8|webm|mov|avi)(\?|$)|^[a-f\d-]{24,}$',
        caseSensitive: false,
      ).hasMatch(title)) {
    return prefix;
  }
  final name = title
      .replaceFirst(
        RegExp(
          r'^(?:第\s*0*\d+\s*[集话期]|(?:EP?|Episode)\s*0*\d+|\d+$)[\s:：.·_-]*',
          caseSensitive: false,
        ),
        '',
      )
      .trim();
  return name.isEmpty || name == series ? prefix : '$prefix · $name';
}

extension PlaybackInfo on LibraryEpisode {
  double? get fraction =>
      (durationMs ?? 0) > 0 ? (positionMs / durationMs!).clamp(0, 1) : null;
  bool get finished => fraction == 1;
  String get timeLabel => [
    if (positionMs > 0) clockText(positionMs),
    if ((durationMs ?? 0) > 0) clockText(durationMs!),
  ].join(' / ');
  String get statusText => finished
      ? '${clockText(durationMs!)}   ·   已看完'
      : positionMs > 0
      ? '已看 $timeLabel'
      : timeLabel;
}
