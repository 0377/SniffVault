import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_sniffing/engine/models/library_item.dart';
import 'package:video_sniffing/engine/models/library_item_kind.dart';
import 'package:video_sniffing/features/tv/tv_library_grid.dart';
import 'package:video_sniffing/providers/engine_host_provider.dart';
import 'package:video_sniffing/providers/library_provider.dart';

import 'fakes/fake_engine_repository.dart';
import 'fakes/fake_ready_engine_host.dart';

LibraryItem _sampleItem({required String id, required String title}) {
  return LibraryItem(
    id: id,
    kind: LibraryItemKind.single,
    title: title,
    createdAtMs: 1,
  );
}

Widget _gridApp({
  required List<LibraryItem> items,
  Size size = const Size(900, 600),
}) {
  final fake = FakeEngineRepository(libraryItems: items);
  return ProviderScope(
    overrides: [
      engineHostProvider.overrideWith((ref) async {
        final host = FakeReadyEngineHost();
        ref.onDispose(host.dispose);
        return host;
      }),
      engineRepositoryProvider.overrideWithValue(fake),
    ],
    child: MediaQuery(
      data: MediaQueryData(size: size),
      child: const MaterialApp(home: TvLibraryGrid()),
    ),
  );
}

void main() {
  testWidgets('TV separates loading, retry and empty states', (t) async {
    var attempt = 0;
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          shelfProvider.overrideWith((ref) async {
            if (++attempt == 1) throw Exception('unavailable');
            return Shelf([], {}, {});
          }),
        ],
        child: const MaterialApp(home: TvLibraryGrid()),
      ),
    );
    expect(find.textContaining('片库为空'), findsNothing);
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1));
    expect(attempt, 1);
    expect(find.text('重新加载片库'), findsOneWidget);
    await t.tap(find.text('重新加载片库'));
    await t.pumpAndSettle();
    expect(find.textContaining('片库为空'), findsOneWidget);
    expect(attempt, 2);
  });

  testWidgets('TV aligns unfocused titles across films and series', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1920, 1080);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      _gridApp(
        items: [
          const LibraryItem(
            id: 'focused',
            title: 'Focus',
            kind: LibraryItemKind.single,
            createdAtMs: 3,
          ),
          _sampleItem(id: 'a', title: 'Alpha'),
          const LibraryItem(
            id: 'b',
            title: 'Beta',
            kind: LibraryItemKind.series,
            season: 2,
            createdAtMs: 2,
          ),
        ],
      ),
    );
    await t.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key('tv_library_item_0')),
        matching: find.text('Focus'),
      ),
      findsOneWidget,
    );
    expect(
      t.getTopLeft(find.text('Alpha')).dy,
      t.getTopLeft(find.text('Beta')).dy,
    );
    expect(find.textContaining('第 2 季'), findsOneWidget);
  });

  testWidgets('U11 TvLibraryGrid first item is focusable', (tester) async {
    await tester.pumpWidget(
      _gridApp(
        items: [
          _sampleItem(id: 'a', title: 'Alpha'),
          _sampleItem(id: 'b', title: 'Beta'),
        ],
      ),
    );
    await tester.pump();
    await tester.pump();

    final firstItem = find.byKey(const Key('tv_library_item_0'));
    expect(firstItem, findsOneWidget);

    final focusFinder = find.descendant(
      of: firstItem,
      matching: find.byType(Focus),
    );
    expect(focusFinder, findsOneWidget);

    final focusWidget = tester.widget<Focus>(focusFinder);
    expect(focusWidget.autofocus, isTrue);

    final primaryFocus = FocusManager.instance.primaryFocus;
    expect(primaryFocus, isNotNull);
    expect(primaryFocus!.hasFocus, isTrue);
    expect(
      primaryFocus.context!.findAncestorWidgetOfExactType<TvLibraryGridTile>(),
      isNotNull,
    );
  });
}
