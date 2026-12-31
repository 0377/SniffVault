import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_sniffing/providers/device_profile.dart';
import 'package:video_sniffing/shell/shell_destinations.dart';

import '../ui/app_theme.dart';
import '../ui/storage.dart';
import '../providers/tasks_provider.dart';
import '../engine/models/task_status.dart';

export 'shell_destinations.dart' show kAddShellBranchIndex;

const kAppShellBreakpoint = 600.0;

class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  void _onTap(int destinationIndex, bool isTelevision) {
    final branchIndex = shellBranchIndexForDestination(
      destinationIndex,
      isTelevision: isTelevision,
    );
    navigationShell.goBranch(
      branchIndex,
      initialLocation: branchIndex == navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isTelevision = ref.watch(isTelevisionProvider).value ?? false;
    final destinations = visibleShellDestinations(isTelevision: isTelevision);
    final selectedIndex = shellDestinationIndexForBranch(
      navigationShell.currentIndex,
      isTelevision: isTelevision,
    );
    final useRail = MediaQuery.sizeOf(context).width >= kAppShellBreakpoint;
    final body = navigationShell;
    final count = ref.watch(
      tasksProvider.select(
        (tasks) => tasks
            .where(
              (t) =>
                  t.parentId == null &&
                  t.status != TaskStatus.completed &&
                  t.status != TaskStatus.cancelled,
            )
            .length,
      ),
    );
    Widget icon(NavigationDestination d) => d.label == '任务' && count > 0
        ? Badge.count(
            count: count,
            backgroundColor: context.colors.primary,
            textColor: context.colors.onPrimary,
            child: d.icon,
          )
        : d.icon;
    if (context.desktop && !isTelevision) {
      return Scaffold(
        body: Row(
          children: [
            _Sidebar(
              selected: selectedIndex,
              count: count,
              onSelect: (i) => _onTap(i, false),
            ),
            Expanded(child: body),
          ],
        ),
      );
    }
    if (useRail) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: selectedIndex,
              onDestinationSelected: (index) => _onTap(index, isTelevision),
              labelType: NavigationRailLabelType.all,
              destinations: destinations
                  .map(
                    (d) => NavigationRailDestination(
                      icon: icon(d),
                      label: Text(d.label),
                    ),
                  )
                  .toList(),
            ),
            const VerticalDivider(width: 1),
            Expanded(child: body),
          ],
        ),
      );
    }
    return Scaffold(
      body: body,
      bottomNavigationBar:
          GoRouterState.of(context).uri.path.startsWith('/library/')
          ? null
          : NavigationBar(
              height: 62,
              animationDuration: Cinema.motion(context),
              selectedIndex: selectedIndex,
              onDestinationSelected: (index) => _onTap(index, isTelevision),
              destinations: [
                for (final d in destinations)
                  NavigationDestination(icon: icon(d), label: d.label),
              ],
            ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.selected,
    required this.count,
    required this.onSelect,
  });
  final int selected, count;
  final ValueChanged<int> onSelect;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget entry(int index) {
      final d = kShellDestinations[index];
      final active = selected == index;
      final color = active ? c.primary : c.onSurfaceVariant;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: PressFeedback(
          child: AnimatedContainer(
            duration: Cinema.motion(context, Cinema.hover),
            decoration: BoxDecoration(
              borderRadius: Cinema.button,
              color: active ? Cinema.selected : Colors.transparent,
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: Cinema.button,
                onTap: () => onSelect(index),
                child: Semantics(
                  selected: active,
                  child: Container(
                    height: 50,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        IconTheme(
                          data: IconThemeData(color: color, size: 21),
                          child: d.icon,
                        ),
                        const SizedBox(width: 15),
                        Text(
                          d.label,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: active
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: color,
                          ),
                        ),
                        if (index == 2 && count > 0) ...[
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: c.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              count > 99 ? '99+' : '$count',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      width: (MediaQuery.sizeOf(context).width * .145).clamp(182, 208),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        border: Border(right: BorderSide(color: c.outlineVariant)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, b) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: b.maxHeight),
              child: IntrinsicHeight(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 30, 0, 26),
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(9),
                            child: Image.asset(
                              'assets/branding/app_icon.png',
                              width: 40,
                              height: 40,
                              cacheWidth: 100,
                            ),
                          ),
                          const SizedBox(width: 11),
                          const Flexible(
                            child: Text(
                              '嗅影库',
                              style: TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    entry(0),
                    entry(1),
                    entry(2),
                    const Spacer(),
                    if (b.maxHeight >= 500) ...[
                      const Padding(
                        padding: EdgeInsets.all(11),
                        child: StorageMeter(),
                      ),
                      const Divider(height: 32, indent: 8, endIndent: 8),
                    ],
                    entry(4),
                    const SizedBox(height: 25),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
