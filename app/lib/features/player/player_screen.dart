import 'dart:async';

import 'package:flutter/material.dart';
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
  late final EngineRepository _repo;
  LocalPlayerController? _playerController;
  StreamSubscription<bool>? _playingSubscription;
  late final PlaybackProgress _progress;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _repo = ref.read(engineRepositoryProvider);
    _init();
  }

  void _init() {
    final episode = _findEpisode(_repo, widget.episodeId);
    if (episode == null) {
      return;
    }

    _progress = PlaybackProgress(episode.positionMs);
    final controller = LocalPlayerController(
      episode.filePath,
      episode.positionMs,
    );
    _playerController = controller;
    _playingSubscription = controller.player.stream.playing.listen((playing) {
      if (!playing && mounted) _persistPosition();
    });
  }

  LibraryEpisode? _findEpisode(EngineRepository repo, String episodeId) {
    for (final item in repo.listLibrary()) {
      for (final episode in repo.listEpisodes(item.id)) {
        if (episode.id == episodeId) {
          return episode;
        }
      }
    }
    return null;
  }

  void _persistPosition({bool refresh = true}) {
    final controller = _playerController;
    if (controller == null) return;
    _progress.save(controller.player.state.position.inMilliseconds, (
      positionMs,
    ) {
      _repo.setEpisodePosition(widget.episodeId, positionMs);
      if (refresh) ref.invalidate(libraryProvider);
    });
  }

  void _handleBack() {
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _persistPosition();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _playingSubscription?.cancel();
    final controller = _playerController;
    if (controller != null) {
      _persistPosition(refresh: false);
      unawaited(controller.dispose());
    }

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _playerController;
    if (controller == null) {
      return Scaffold(
        appBar: AppBar(leading: BackButton(onPressed: _handleBack)),
        body: const Center(child: Text('找不到分集')),
      );
    }

    return PopScope(
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) _persistPosition();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            Video(
              controller: controller.controller,
              controls: MaterialVideoControls,
              fill: Colors.black,
            ),
            SafeArea(
              child: Row(
                children: [
                  IconButton(
                    key: const Key('player_back'),
                    icon: const Icon(Icons.arrow_back, color: Colors.white),
                    onPressed: _handleBack,
                  ),
                  const Spacer(),
                  IconButton(
                    key: const Key('player_cast'),
                    icon: const Icon(Icons.cast, color: Colors.white),
                    tooltip: '投送到 TV',
                    onPressed: () =>
                        requestCast(context, ref, widget.episodeId),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
