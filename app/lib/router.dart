import 'features/tv/tv_library_grid.dart';
import 'providers/device_profile.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_sniffing/features/add/add_screen.dart';
import 'package:video_sniffing/features/browse/browse_screen.dart';
import 'package:video_sniffing/features/library/library_detail_screen.dart';
import 'package:video_sniffing/features/library/library_screen.dart';
import 'package:video_sniffing/features/cast/cast_player_screen.dart';
import 'package:video_sniffing/features/player/player_screen.dart';
import 'package:video_sniffing/features/cast/trusted_devices_screen.dart';
import 'package:video_sniffing/features/settings/settings_screen.dart';
import 'package:video_sniffing/features/tasks/tasks_screen.dart';
import 'package:video_sniffing/shell/shell_selector.dart';

import 'ui/app_theme.dart';

final _rootNavigatorKey = GlobalKey<NavigatorState>();

final appRouterProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    navigatorKey: _rootNavigatorKey,
    initialLocation: '/library',
    routes: [
      StatefulShellRoute(
        navigatorContainerBuilder: (context, shell, branches) =>
            _BranchStack(index: shell.currentIndex, branches: branches),
        builder: (context, state, navigationShell) =>
            ShellSelector(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/library',
                pageBuilder: (_, state) => NoTransitionPage<void>(
                  key: state.pageKey,
                  child: Consumer(
                    builder: (context, ref, _) =>
                        ref.watch(isTelevisionProvider).value == true
                        ? const TvLibraryGrid()
                        : const _LibraryBackdrop(),
                  ),
                ),
                routes: [
                  GoRoute(
                    path: ':itemId',
                    pageBuilder: (context, state) => CustomTransitionPage<void>(
                      key: state.pageKey,
                      transitionDuration: Cinema.motion(context, Cinema.enter),
                      reverseTransitionDuration: Cinema.motion(
                        context,
                        Cinema.leave,
                      ),
                      transitionsBuilder: (_, a, _, child) {
                        final curve = a.drive(
                          CurveTween(curve: Curves.easeOutCubic),
                        );
                        return FadeTransition(
                          opacity: curve,
                          child: SlideTransition(
                            position: Tween(
                              begin: const Offset(0, .025),
                              end: Offset.zero,
                            ).animate(curve),
                            child: child,
                          ),
                        );
                      },
                      child: LibraryDetailScreen(
                        itemId: state.pathParameters['itemId']!,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/browse',
                builder: (_, _) => const BrowseScreen(),
                routes: [
                  GoRoute(
                    parentNavigatorKey: _rootNavigatorKey,
                    path: 'wizard',
                    builder: (_, _) => const BrowseWizardPage(),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(path: '/tasks', builder: (_, _) => const TasksScreen()),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/add',
                builder: (_, state) =>
                    AddScreen(initialUrl: state.uri.queryParameters['url']),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (_, _) => const SettingsScreen(),
                routes: [
                  GoRoute(
                    parentNavigatorKey: _rootNavigatorKey,
                    path: 'trusted-devices',
                    builder: (_, _) => const TrustedDevicesScreen(),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        parentNavigatorKey: _rootNavigatorKey,
        path: '/play/cast',
        builder: (_, state) {
          final sessionId = state.uri.queryParameters['session_id'] ?? '';
          return CastPlayerScreen(
            key: ValueKey(sessionId),
            sessionId: sessionId,
          );
        },
      ),
      GoRoute(
        parentNavigatorKey: _rootNavigatorKey,
        path: '/play/:episodeId',
        builder: (_, state) =>
            PlayerScreen(episodeId: state.pathParameters['episodeId']!),
      ),
    ],
  );
});

// Keep navigator elements mounted. Only the incoming branch needs an opacity
// layer. The previous page stays opaque behind it, even during an interruption.
class _BranchStack extends StatefulWidget {
  const _BranchStack({required this.index, required this.branches});
  final int index;
  final List<Widget> branches;
  @override
  State<_BranchStack> createState() => _BranchStackState();
}

class _BranchStackState extends State<_BranchStack>
    with SingleTickerProviderStateMixin {
  late final anim = AnimationController(vsync: this, value: 1)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted && previous != null) {
        setState(() => previous = null);
      }
    });
  late final opacity = anim.drive(CurveTween(curve: Curves.easeOutCubic));
  int? previous;
  @override
  void didUpdateWidget(_BranchStack old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index) {
      previous = old.index;
      anim.duration = Cinema.motion(context);
      anim.forward(from: 0);
    }
  }

  @override
  void dispose() {
    anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final index = widget.index;
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final i in [
          for (int j = 0; j < widget.branches.length; j++)
            if (j != index) j,
          index,
        ])
          Offstage(
            key: ValueKey(i),
            offstage: i != index && i != previous,
            child: FadeTransition(
              opacity: i == index ? opacity : kAlwaysCompleteAnimation,
              child: IgnorePointer(
                ignoring: i != index,
                child: ExcludeFocus(
                  excluding: i != index,
                  child: TickerMode(
                    enabled: i == index,
                    child: RepaintBoundary(
                      child: _BranchActivity(
                        phase: i == previous
                            ? _BranchPhase.leaving
                            : i != index
                            ? _BranchPhase.hidden
                            : previous == null
                            ? _BranchPhase.active
                            : _BranchPhase.entering,
                        child: widget.branches[i],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

enum _BranchPhase { hidden, leaving, entering, active }

class _BranchActivity extends InheritedWidget {
  const _BranchActivity({required this.phase, required super.child});
  final _BranchPhase phase;
  @override
  bool updateShouldNotify(_BranchActivity old) => phase != old.phase;
}

// Only the desktop library gets a short-lived snapshot. A pointer or key
// event during entry must immediately restore live painting.
class _LibraryBackdrop extends StatefulWidget {
  const _LibraryBackdrop();
  @override
  State<_LibraryBackdrop> createState() => _LibraryBackdropState();
}

class _LibraryBackdropState extends State<_LibraryBackdrop> {
  final snapshot = SnapshotController();
  Animation<double>? secondary;
  _BranchPhase phase = _BranchPhase.active;
  bool interacting = false;
  bool listening = false;
  bool covered = false;
  bool enabled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animation = ModalRoute.of(context)?.secondaryAnimation;
    if (secondary != animation) {
      secondary?.removeStatusListener(_statusChanged);
      secondary = animation;
      secondary?.addStatusListener(_statusChanged);
    }
    final size = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    // Cap the transient RGBA texture at roughly 16 MB.
    enabled =
        context.desktop &&
        !MediaQuery.disableAnimationsOf(context) &&
        size.width * size.height * dpr * dpr <= 4000000;
    final next =
        context.dependOnInheritedWidgetOfExactType<_BranchActivity>()?.phase ??
        _BranchPhase.active;
    if (next != phase) interacting = false;
    phase = next;
    _sync();
  }

  void _sync() {
    final entering = enabled && phase == _BranchPhase.entering && !interacting;
    if (entering != listening) {
      listening = entering;
      if (listening) {
        FocusManager.instance.addEarlyKeyEventHandler(_onKey);
      } else {
        FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
      }
    }
    // Offstage tickers may remain paused mid-transition indefinitely.
    snapshot.allowSnapshotting =
        enabled &&
        phase != _BranchPhase.hidden &&
        (phase == _BranchPhase.leaving || covered || entering);
  }

  void _onInput([PointerEvent? event]) {
    if (!listening) return;
    interacting = true;
    _sync();
  }

  KeyEventResult _onKey(KeyEvent event) {
    _onInput();
    return KeyEventResult.ignored;
  }

  void _statusChanged(AnimationStatus status) {
    if (!status.isAnimating) {
      covered = false;
      _sync();
      return;
    }
    // Let the Hero take its poster out of the grid before caching the backdrop.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      covered = secondary?.isAnimating == true;
      _sync();
    });
  }

  @override
  void dispose() {
    secondary?.removeStatusListener(_statusChanged);
    if (listening) FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    snapshot.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _onInput,
    onPointerSignal: _onInput,
    onPointerPanZoomStart: _onInput,
    child: SnapshotWidget(
      controller: snapshot,
      mode: SnapshotMode.permissive,
      autoresize: true,
      child: const LibraryScreen(),
    ),
  );
}
