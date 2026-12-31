import 'package:flutter_test/flutter_test.dart';
import 'package:video_sniffing/engine/models/library_item.dart';
import 'package:video_sniffing/engine/models/library_item_kind.dart';
import 'package:video_sniffing/features/library/merge_candidates.dart';

void main() {
  LibraryItem series(String title, [int? season]) => LibraryItem(
    id: '$title-$season',
    title: title,
    kind: LibraryItemKind.series,
    season: season,
    createdAtMs: 1,
  );

  test('迁移副本只可合并到相同基础标题和季数的剧集', () {
    final item = series('剧（副本 2）');
    expect(isMergeCandidate(item, series('剧')), isTrue);
    expect(isMergeCandidate(item, series('剧（副本 10）')), isTrue);
    expect(isMergeCandidate(item, series('剧', 1)), isFalse);
    expect(isMergeCandidate(item, series('其它')), isFalse);
    expect(isMergeCandidate(item, item), isFalse);
  });
}
