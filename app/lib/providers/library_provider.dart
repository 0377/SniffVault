import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../engine/models/library_episode.dart';
import '../engine/models/library_item.dart';
import '../engine/engine_host.dart';
import 'engine_host_provider.dart';
import 'engine_repository.dart';

class Shelf {
  Shelf(this.items, this.episodes, this.times) {
    items.sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
    for (final item in items) {
      byId[item.id] = item;
      for (final ep in episodes[item.id] ?? const <LibraryEpisode>[]) {
        byEpisode[ep.id] = ep;
        if (ep.positionMs <= 0) continue;
        final prev = current[item.id];
        if (prev == null || (times[ep.id] ?? 0) >= (times[prev.id] ?? 0)) {
          current[item.id] = ep;
        }
      }
    }
    recent = items.where((i) => current.containsKey(i.id)).toList()
      ..sort(compareRecent);
  }
  final List<LibraryItem> items;
  final Map<String, List<LibraryEpisode>> episodes;
  final Map<String, int> times;
  final byId = <String, LibraryItem>{};
  final byEpisode = <String, LibraryEpisode>{};
  final current = <String, LibraryEpisode>{};
  late final List<LibraryItem> recent;
  int compareRecent(LibraryItem a, LibraryItem b) {
    int rank(LibraryItem item) =>
        current.containsKey(item.id) ? times[current[item.id]!.id] ?? 0 : -1;
    final r = rank(b).compareTo(rank(a));
    return r != 0 ? r : b.createdAtMs.compareTo(a.createdAtMs);
  }

  static Shelf load(EngineHost host) {
    final data = host.librarySnapshot();
    final episodes = <String, List<LibraryEpisode>>{};
    final times = <String, int>{};
    for (final row in data['episodes'] as List) {
      final ep = LibraryEpisode.fromJson(row[0]);
      (episodes[ep.itemId] ??= []).add(ep);
      times[ep.id] = row[1];
    }
    return Shelf(
      [for (final i in data['items']) LibraryItem.fromJson(i)],
      episodes,
      times,
    );
  }
}

final shelfProvider = FutureProvider<Shelf>((ref) {
  final repo = ref.watch(engineRepositoryProvider);
  if (repo is EngineHostRepository) return repo.background(Shelf.load);
  final items = repo.listLibrary().toList();
  return Shelf(items, {
    for (final i in items)
      i.id: repo.listEpisodes(i.id).toList()
        ..sort((a, b) => a.index.compareTo(b.index)),
  }, {});
}, retry: (_, _) => null);
final libraryProvider = Provider<List<LibraryItem>>(
  (ref) => ref.watch(shelfProvider).value?.items ?? const [],
);
