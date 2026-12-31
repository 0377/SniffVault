import '../../providers/device_profile.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import '../../ui/app_theme.dart';
import '../library/media_text.dart';
import '../library/widgets/poster_thumbnail.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:video_sniffing/engine/models/library_episode.dart';
import 'package:video_sniffing/features/cast/cast_actions.dart';
import 'package:video_sniffing/features/player/player_controller.dart';
import 'package:video_sniffing/providers/engine_host_provider.dart';
import 'package:video_sniffing/providers/engine_repository.dart';
import 'package:video_sniffing/providers/library_provider.dart';

class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({super.key, required this.episodeId});

  final String episodeId;

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen>
    with WidgetsBindingObserver {
  late final EngineRepository repo;
  LocalPlayerController? controller;
  late PlaybackProgress progress;
  LibraryEpisode? episode;
  late Shelf shelf;
  Timer? checkpoint;
  bool firstFrame = false;
  bool loading = true, switching = false, leaving = false;
  final subscriptions = <StreamSubscription>[];
  Future<void> writes = Future.value();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    repo = ref.read(engineRepositoryProvider);
    _init();
  }

  Future<void> _init() async {
    try {
      shelf = await ref.read(shelfProvider.future);
      if (!mounted) return;
      final ep = shelf.byEpisode[widget.episodeId];
      if (ep == null) return;
      episode = ep;
      progress = PlaybackProgress(ep.positionMs);
      final local = LocalPlayerController(
        ep.filePath,
        resumeAt(ep.positionMs, ep.durationMs),
      );
      controller = local;
      local.controller.waitUntilFirstFrameRendered
          .timeout(const Duration(seconds: 4), onTimeout: () {})
          .then((_) {
            if (mounted) setState(() => firstFrame = true);
          });
      final player = local.player;
      subscriptions.add(
        player.stream.playing.listen((playing) {
          if (!playing && mounted && !switching) _save();
        }),
      );
      subscriptions.add(
        player.stream.completed.listen((done) {
          if (done && mounted && !switching) _save(finished: true);
        }),
      );
      checkpoint = Timer.periodic(const Duration(seconds: 5), (_) {
        if (!switching && player.state.playing) _save();
      });
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _save({bool finished = false}) {
    final ep = episode, state = controller?.player.state;
    if (ep == null || state == null || switching) return writes;
    final duration = state.duration.inMilliseconds;
    final position = (finished || state.completed) && duration > 0
        ? duration
        : state.position.inMilliseconds;
    progress.save(position, (ms) {
      final id = ep.id;
      writes = writes.then((_) => _write(repo, id, ms, duration)).catchError((
        Object error,
      ) {
        progress = PlaybackProgress(-1);
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('无法保存观看进度，请检查本机存储')));
        }
      });
    });
    return writes;
  }

  static Future<void> _write(
    EngineRepository repo,
    String id,
    int ms,
    int duration,
  ) async {
    if (repo is EngineHostRepository) {
      await repo.background((host) => host.recordPlayback(id, ms, duration));
    } else {
      repo.setEpisodePosition(id, ms);
    }
  }

  Future<void> _back() async {
    if (leaving) return;
    leaving = true;
    await _save();
    if (mounted) Navigator.pop(context);
  }

  Future<void> _switch(LibraryEpisode ep) async {
    if (switching || episode == ep || leaving) return;
    final pending = _save();
    switching = true;
    try {
      await pending;
      if (!mounted || leaving) return;
      ref.invalidate(shelfProvider);
      shelf = await ref.read(shelfProvider.future);
      if (!mounted || leaving) return;
      final next = shelf.byEpisode[ep.id] ?? ep;
      final position = resumeAt(next.positionMs, next.durationMs);
      final p = controller!.player;
      await p.open(
        Media(
          next.filePath,
          start: position > 0 ? Duration(milliseconds: position) : null,
        ),
      );
      if (!mounted) return;
      progress = PlaybackProgress(next.positionMs);
      setState(() => episode = next);
    } finally {
      switching = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _save();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    checkpoint?.cancel();
    for (final s in subscriptions) {
      s.cancel();
    }
    if (!leaving) _save();
    unawaited(controller?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final local = controller, ep = episode;
    if (ep == null || local == null) {
      return Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(leading: BackButton(onPressed: _back)),
        body: Center(
          child: loading
              ? const CircularProgressIndicator()
              : const Text('找不到分集'),
        ),
      );
    }
    final tv = ref.watch(isTelevisionProvider).value == true;
    final item = shelf.byId[ep.itemId]!;
    final episodes = shelf.episodes[ep.itemId]!;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _back();
        } else {
          ref.invalidate(shelfProvider);
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            Video(
              controller: local.controller,
              fill: Colors.black,
              controls: (video) => _Controls(
                video: video,
                player: local.player,
                title: item.title,
                episode: ep,
                episodes: episodes,
                back: _back,
                select: _switch,
                cast: tv ? null : () => requestCast(context, ref, episode!.id),
              ),
            ),
            if (item.posterPath != null)
              IgnorePointer(
                child: AnimatedSwitcher(
                  duration: Cinema.motion(context),
                  child: firstFrame
                      ? const SizedBox.shrink()
                      : PosterThumbnail(
                          posterPath: item.posterPath,
                          title: item.title,
                          width: double.infinity,
                          height: double.infinity,
                          radius: 0,
                        ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Controls extends StatefulWidget {
  const _Controls({
    required this.video,
    required this.player,
    required this.title,
    required this.episode,
    required this.episodes,
    required this.back,
    required this.select,
    required this.cast,
  });
  final VideoState video;
  final Player player;
  final String title;
  final LibraryEpisode episode;
  final List<LibraryEpisode> episodes;
  final VoidCallback back;
  final VoidCallback? cast;
  final ValueChanged<LibraryEpisode> select;
  @override
  State<_Controls> createState() => _ControlsState();
}

class _ControlsState extends State<_Controls> {
  Timer? timer;
  bool visible = true;
  double? seeking;
  Player get p => widget.player;
  @override
  void initState() {
    super.initState();
    show();
  }

  void show() {
    timer?.cancel();
    if (!visible) setState(() => visible = true);
    timer = Timer(const Duration(seconds: 3), () {
      if (mounted && p.state.playing && seeking == null) {
        setState(() => visible = false);
      }
    });
  }

  void seek(int delta) {
    show();
    final ms = seekTarget(
      p.state.position.inMilliseconds,
      delta,
      p.state.duration.inMilliseconds,
    );
    p.seek(Duration(milliseconds: ms));
  }

  void back() {
    if (widget.video.isFullscreen()) {
      widget.video.exitFullscreen();
    } else {
      widget.back();
    }
  }

  Future<void> pick() async {
    timer?.cancel();
    final ep = await showModalBottomSheet<LibraryEpisode>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView.builder(
          itemCount: widget.episodes.length,
          itemBuilder: (_, i) {
            final ep = widget.episodes[i];
            return ListTile(
              selected: ep.id == widget.episode.id,
              title: Text(
                episodeLabel(ep.index, ep.title, series: widget.title),
              ),
              onTap: () => Navigator.pop(c, ep),
            );
          },
        ),
      ),
    );
    if (!mounted) return;
    if (ep != null) widget.select(ep);
    show();
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): () {
          show();
          p.playOrPause();
        },
        const SingleActivator(LogicalKeyboardKey.select): () {
          show();
          p.playOrPause();
        },
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => seek(-10000),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => seek(10000),
        const SingleActivator(LogicalKeyboardKey.keyF):
            widget.video.toggleFullscreen,
        const SingleActivator(LogicalKeyboardKey.escape): back,
      },
      child: Focus(
        autofocus: true,
        child: MouseRegion(
          onHover: (_) => show(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (visible) {
                setState(() => visible = false);
              } else {
                show();
              }
            },
            onDoubleTapDown: (d) => seek(
              d.localPosition.dx < context.size!.width / 2 ? -10000 : 10000,
            ),
            child: IgnorePointer(
              ignoring: !visible,
              child: AnimatedOpacity(
                opacity: visible ? 1 : 0,
                duration: Cinema.motion(context),
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black87,
                        Colors.transparent,
                        Colors.transparent,
                        Colors.black87,
                      ],
                      stops: [0, .27, .62, 1],
                    ),
                  ),
                  child: Theme(
                    data: AppTheme.dark,
                    child: SafeArea(
                      child: Column(
                        children: [
                          Row(
                            children: [
                              IconButton(
                                key: const Key('player_back'),
                                onPressed: back,
                                icon: const Icon(Icons.arrow_back),
                              ),
                              Expanded(
                                child: Text(
                                  [
                                    widget.title,
                                    if (widget.episodes.length > 1)
                                      '第 ${widget.episode.index} 集',
                                  ].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white),
                                ),
                              ),
                              if (widget.episodes.length > 1)
                                IconButton(
                                  tooltip: '选集',
                                  onPressed: pick,
                                  icon: const Icon(Icons.playlist_play),
                                ),
                              if (widget.cast != null)
                                IconButton(
                                  key: const Key('player_cast'),
                                  tooltip: '投送到 TV',
                                  onPressed: widget.cast,
                                  icon: const Icon(Icons.cast),
                                ),
                            ],
                          ),
                          const Spacer(),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.replay_10),
                                onPressed: () => seek(-10000),
                              ),
                              StreamBuilder(
                                stream: p.stream.playing,
                                initialData: p.state.playing,
                                builder: (_, s) => IconButton(
                                  iconSize: 42,
                                  icon: Icon(
                                    s.data == true
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                  ),
                                  onPressed: () {
                                    show();
                                    p.playOrPause();
                                  },
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.forward_10),
                                onPressed: () => seek(10000),
                              ),
                            ],
                          ),
                          const Spacer(),
                          StreamBuilder(
                            stream: visible ? p.stream.position : null,
                            initialData: p.state.position,
                            builder: (_, s) {
                              final max = p.state.duration.inMilliseconds
                                  .toDouble();
                              final value =
                                  (seeking ??
                                          p.state.position.inMilliseconds
                                              .toDouble())
                                      .clamp(0.0, max);
                              return Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Slider(
                                    max: max,
                                    value: value,
                                    onChanged: (v) {
                                      show();
                                      setState(() => seeking = v);
                                    },
                                    onChangeEnd: (v) {
                                      p.seek(Duration(milliseconds: v.round()));
                                      setState(() => seeking = null);
                                      show();
                                    },
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            alignment: Alignment.centerLeft,
                                            child: Text(
                                              '${clockText(value.round())} / ${clockText(max.round())}',
                                              style: const TextStyle(
                                                color: Colors.white,
                                              ),
                                            ),
                                          ),
                                        ),
                                        PopupMenuButton<double>(
                                          tooltip: '倍速',
                                          onOpened: () => timer?.cancel(),
                                          onCanceled: show,
                                          onSelected: (r) {
                                            p.setRate(r);
                                            show();
                                          },
                                          itemBuilder: (_) => [
                                            for (final rate in [
                                              .5,
                                              .75,
                                              1.0,
                                              1.25,
                                              1.5,
                                              2.0,
                                            ])
                                              PopupMenuItem(
                                                value: rate,
                                                child: Text('$rate×'),
                                              ),
                                          ],
                                          child: Padding(
                                            padding: const EdgeInsets.all(12),
                                            child: Text(
                                              '${p.state.rate}×',
                                              style: const TextStyle(
                                                color: Colors.white,
                                              ),
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: '全屏',
                                          onPressed:
                                              widget.video.toggleFullscreen,
                                          icon: const Icon(Icons.fullscreen),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
