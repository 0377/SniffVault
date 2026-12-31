import 'package:video_sniffing/engine/models/library_item.dart';
import 'package:video_sniffing/engine/models/library_item_kind.dart';

String _baseTitle(String title) =>
    title.replaceFirst(RegExp(r'（副本 (?:[2-9]|[1-9][0-9]+)）$'), '');

bool isMergeCandidate(LibraryItem source, LibraryItem other) =>
    other.id != source.id &&
    other.kind == LibraryItemKind.series &&
    source.kind == LibraryItemKind.series &&
    _baseTitle(other.title) == _baseTitle(source.title) &&
    other.season == source.season;

List<LibraryItem> mergeCandidatesFor(
  LibraryItem source,
  List<LibraryItem> allItems,
) => allItems.where((other) => isMergeCandidate(source, other)).toList();
