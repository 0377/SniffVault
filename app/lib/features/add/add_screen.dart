import 'package:video_sniffing/providers/engine_repository.dart';
import 'package:flutter/services.dart';
import '../../ui/app_theme.dart';
import '../../providers/tasks_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_sniffing/engine/engine_host.dart';
import 'package:video_sniffing/features/add/resolve_wizard.dart';
import 'package:video_sniffing/providers/device_profile.dart';
import 'package:video_sniffing/providers/download_coordinator.dart';
import 'package:video_sniffing/providers/engine_host_provider.dart';
import 'package:video_sniffing/providers/settings_provider.dart';
import 'package:video_sniffing/ui/error_presenter.dart';
import 'package:video_sniffing/ui/loading_overlay.dart';

class AddScreen extends ConsumerStatefulWidget {
  const AddScreen({super.key, this.initialUrl});

  final String? initialUrl;

  @override
  ConsumerState<AddScreen> createState() => _AddScreenState();
}

class _AddScreenState extends ConsumerState<AddScreen> {
  late final TextEditingController _urlController;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: widget.initialUrl ?? '');
  }

  @override
  void didUpdateWidget(AddScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialUrl != oldWidget.initialUrl &&
        widget.initialUrl != null &&
        widget.initialUrl != _urlController.text) {
      _urlController.text = widget.initialUrl!;
    }
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _resolve() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) return;

    setState(() => _errorMessage = null);
    final repo = ref.read(engineRepositoryProvider);
    final isTelevision = await ref.read(isTelevisionProvider.future);
    if (!mounted) return;

    try {
      final result = await LoadingOverlay.run(
        context,
        () => repo.resolveUrl(url),
      );
      if (!mounted) return;

      final settings = ref.read(settingsProvider);
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (context) => Scaffold(
            appBar: AppBar(title: const Text('确认下载')),
            body: ResolveWizard(
              outcome: result.outcome,
              posterUrl: result.posterUrl,
              defaultQualityLabel: settings.defaultQualityLabel,
              resolveHls: repo.resolveUrl,
              enqueueSingle: repo.enqueueSingleAsync,
              enqueueEpisodes: repo.enqueueEpisodesAsync,
              onOpenBrowser: isTelevision
                  ? null
                  : () => context.go(
                      '/browse?url=${Uri.encodeQueryComponent(url)}',
                    ),
              onEnqueue: (_) async {
                if (!context.mounted || !mounted) return;
                final router = GoRouter.of(context);
                final messenger = ScaffoldMessenger.of(context);
                ref.invalidate(taskSnapshotProvider);
                ref.invalidate(tasksProvider);
                ref.read(downloadCoordinatorProvider).ensureDownloads();
                Navigator.of(context).pop();
                messenger.showSnackBar(
                  const SnackBar(content: Text('已加入下载队列')),
                );
                router.go('/tasks');
              },
            ),
          ),
        ),
      );
    } on EngineException catch (e) {
      final message = presentEngineError(e);
      if (message != null && mounted) {
        setState(() => _errorMessage = message);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(isTelevisionProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('添加视频')),
      body: ListView(
        padding: EdgeInsets.symmetric(
          horizontal: context.desktop
              ? (MediaQuery.sizeOf(context).width - 900).clamp(84, 1600) / 2
              : 20,
          vertical: 24,
        ),
        children: [
          Row(
            children: [
              const Icon(Icons.link),
              const SizedBox(width: 10),
              Expanded(child: Text('视频链接', style: Cinema.section(false))),
              TextButton.icon(
                icon: const Icon(Icons.content_paste, size: 18),
                label: const Text('粘贴'),
                onPressed: () async {
                  final text = (await Clipboard.getData(
                    Clipboard.kTextPlain,
                  ))?.text;
                  if (!context.mounted) return;
                  if (text == null || text.trim().isEmpty) {
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(const SnackBar(content: Text('剪贴板中没有链接')));
                    return;
                  }
                  _urlController.text = text.trim();
                },
              ),
              IconButton(
                tooltip: '清空链接',
                onPressed: () {
                  _urlController.clear();
                  setState(() => _errorMessage = null);
                },
                icon: const Icon(Icons.backspace_outlined, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 18),
          TextField(
            key: const Key('add_url_field'),
            decoration: const InputDecoration(
              labelText: '视频 URL',
              hintText: 'https://',
            ),
            controller: _urlController,
            keyboardType: TextInputType.url,
            maxLines: 3,
          ),
          const SizedBox(height: 16),
          if (_errorMessage != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(
                _errorMessage!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          FilledButton(
            key: const Key('add_resolve_button'),
            onPressed: _resolve,
            child: const Text('解析'),
          ),
        ],
      ),
    );
  }
}
