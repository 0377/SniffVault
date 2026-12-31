import 'dart:async';
import '../candidate_label.dart';
import '../../ui/error_presenter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_sniffing/engine/engine_host.dart';
import 'package:video_sniffing/engine/models/download_auth.dart';
import 'package:video_sniffing/engine/models/resolve_types.dart';
import 'package:video_sniffing/features/add/widgets/episode_multi_select.dart';
import 'package:video_sniffing/features/add/widgets/quality_picker.dart';

typedef ResolveHlsCallback = Future<ResolveUrlResult> Function(String url);
typedef EnqueueSingleCallback =
    FutureOr<String> Function({
      required String title,
      required String url,
      String? qualityLabel,
      DownloadAuth? auth,
      String? posterUrl,
    });
typedef EnqueueEpisodesCallback =
    FutureOr<EnqueueEpisodesResult> Function({
      required String listTitle,
      int? season,
      required List<(int index, String title, String url)> episodes,
      String? qualityLabel,
      DownloadAuth? auth,
      String? posterUrl,
    });

class ResolveWizard extends StatefulWidget {
  const ResolveWizard({
    super.key,
    required this.outcome,
    required this.onEnqueue,
    this.posterUrl,
    this.resolveHls,
    this.enqueueSingle,
    this.enqueueEpisodes,
    this.defaultQualityLabel,
    this.onOpenBrowser,
    this.auth,
  });

  final ResolveOutcome outcome;
  final Future<void> Function(BuildContext context) onEnqueue;
  final String? posterUrl;
  final ResolveHlsCallback? resolveHls;
  final EnqueueSingleCallback? enqueueSingle;
  final EnqueueEpisodesCallback? enqueueEpisodes;
  final String? defaultQualityLabel;
  final VoidCallback? onOpenBrowser;
  final DownloadAuth? auth;

  @override
  State<ResolveWizard> createState() => _ResolveWizardState();
}

class _ResolveWizardState extends State<ResolveWizard> {
  late final TextEditingController _titleController;
  ResourceCandidate? _selectedCandidate;
  List<ResourceCandidate> _variants = [];
  ResourceCandidate? _downloadSource;
  int _requestId = 0;
  String? _qualityError;
  var _loadingQualities = false;
  List<Episode> _selectedEpisodes = [];
  var _enqueueing = false;

  @override
  void initState() {
    super.initState();
    final outcome = widget.outcome;
    if (outcome is ResolveOutcomeSingle) {
      _titleController = TextEditingController(
        text: outcome.candidate.title ?? '',
      );
    } else if (outcome is ResolveOutcomeEpisodeList) {
      _titleController = TextEditingController(text: outcome.episodeList.title);
    } else if (outcome is ResolveOutcomeCandidates &&
        outcome.candidates.length == 1) {
      _titleController = TextEditingController(
        text: outcome.candidates.first.title ?? '',
      );
      _selectCandidate(outcome.candidates.first);
    } else {
      _titleController = TextEditingController();
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _selectCandidate(ResourceCandidate candidate) async {
    final request = ++_requestId;
    final resolve = widget.resolveHls;
    final needsLookup =
        candidate.quality == null &&
        candidate.kind == MediaKind.hls &&
        resolve != null;
    setState(() {
      _selectedCandidate = candidate;
      _variants = [];
      _downloadSource = needsLookup ? null : candidate;
      _loadingQualities = needsLookup;
      _qualityError = null;
    });
    if (!needsLookup) return;
    try {
      final result = await resolve(candidate.url);
      if (!mounted || request != _requestId) return;
      final variants = switch (result.outcome) {
        ResolveOutcomeSingle(:final candidate) => [candidate],
        ResolveOutcomeCandidates(:final candidates) => candidates,
        _ => <ResourceCandidate>[],
      };
      setState(() {
        _loadingQualities = false;
        if (variants.isEmpty) {
          _qualityError = result.outcome is ResolveOutcomeNeedsBrowser
              ? '无法访问播放列表，请在浏览页确认登录状态。'
              : '没有找到可下载的媒体。';
          return;
        }
        _variants = variants;
        _downloadSource = variants.firstWhere(
          (source) => source.quality?.label == widget.defaultQualityLabel,
          orElse: () => variants.reduce(
            (a, b) => (a.quality?.bandwidth ?? 0) >= (b.quality?.bandwidth ?? 0)
                ? a
                : b,
          ),
        );
      });
    } catch (_) {
      if (!mounted || request != _requestId) return;
      setState(() {
        _loadingQualities = false;
        _qualityError = '清晰度获取失败，请检查网络或登录状态。';
      });
    }
  }

  Future<void> _enqueueSingle() async {
    if (_enqueueing) return;
    final candidate = switch (widget.outcome) {
      ResolveOutcomeSingle(:final candidate) => candidate,
      ResolveOutcomeCandidates() => _downloadSource,
      _ => null,
    };
    if (candidate == null || widget.enqueueSingle == null) return;

    setState(() => _enqueueing = true);
    try {
      await widget.enqueueSingle!(
        title: _titleController.text.trim().isEmpty
            ? (candidate.title ?? '未命名')
            : _titleController.text.trim(),
        url: candidate.url,
        qualityLabel: candidate.quality?.label ?? widget.defaultQualityLabel,
        auth: widget.auth,
        posterUrl: widget.posterUrl,
      );
      if (mounted) await widget.onEnqueue(context);
    } on EngineException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(presentEngineError(e) ?? '无法加入下载，请检查链接并重试')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _enqueueing = false);
      }
    }
  }

  Future<void> _enqueueEpisodes() async {
    if (_enqueueing || widget.enqueueEpisodes == null) return;
    final outcome = widget.outcome;
    if (outcome is! ResolveOutcomeEpisodeList) return;
    if (_selectedEpisodes.isEmpty) return;

    setState(() => _enqueueing = true);
    try {
      await widget.enqueueEpisodes!(
        listTitle: _titleController.text.trim(),
        season: outcome.episodeList.season,
        episodes: _selectedEpisodes
            .map((e) => (e.index, e.title, e.url))
            .toList(),
        qualityLabel: widget.defaultQualityLabel,
        auth: widget.auth,
        posterUrl: widget.posterUrl,
      );
      if (mounted) await widget.onEnqueue(context);
    } on EngineException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(presentEngineError(e) ?? '无法加入下载，请检查链接并重试')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _enqueueing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return switch (widget.outcome) {
      ResolveOutcomeSingle(:final candidate) => _buildSingle(
        context,
        candidate,
      ),
      ResolveOutcomeCandidates(:final candidates) => _buildCandidates(
        context,
        candidates,
      ),
      ResolveOutcomeEpisodeList(:final episodeList) => _buildEpisodeList(
        context,
        episodeList,
      ),
      ResolveOutcomeNeedsBrowser(:final reason) => _buildNeedsBrowser(
        context,
        reason,
      ),
    };
  }

  Widget _buildSingle(BuildContext context, ResourceCandidate candidate) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          [
            Uri.tryParse(candidate.url)?.host ?? '',
            candidate.kind.jsonValue.toUpperCase(),
            ?candidate.quality?.label,
          ].join(' · '),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('resolve_title_field'),
          decoration: const InputDecoration(
            labelText: '标题',
            border: OutlineInputBorder(),
          ),
          controller: _titleController,
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _enqueueing ? null : _enqueueSingle,
          child: const Text('下载'),
        ),
      ],
    );
  }

  Widget _buildCandidates(
    BuildContext context,
    List<ResourceCandidate> candidates,
  ) {
    final selected = _selectedCandidate;
    final showQualityPicker =
        selected != null &&
        selected.quality == null &&
        selected.kind == MediaKind.hls;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(candidates.every((c) => c.quality != null) ? '选择清晰度' : '选择资源'),
        const SizedBox(height: 8),
        ...candidates.map(
          (candidate) => ListTile(
            title: Text(
              candidateLabel(candidate),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              candidate.quality?.label ?? candidate.kind.jsonValue,
            ),
            selected: selected?.id == candidate.id,
            onTap: () => _selectCandidate(candidate),
          ),
        ),
        if (showQualityPicker) ...[
          const SizedBox(height: 16),
          if (_loadingQualities)
            const Center(child: CircularProgressIndicator())
          else if (_qualityError != null) ...[
            Text(
              _qualityError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            TextButton(
              onPressed: () => _selectCandidate(selected),
              child: const Text('重试'),
            ),
          ] else if (_variants.length == 1)
            Text(_variants.single.quality?.label ?? '原始画质')
          else if (_variants.isNotEmpty)
            QualityPicker(
              sources: _variants,
              selected: _downloadSource,
              onSelected: (source) => setState(() => _downloadSource = source),
            )
          else
            const Text('使用默认清晰度'),
        ],
        if (selected != null) ...[
          const SizedBox(height: 16),
          TextField(
            key: const Key('resolve_title_field'),
            decoration: const InputDecoration(
              labelText: '标题',
              border: OutlineInputBorder(),
            ),
            controller: _titleController,
          ),
        ],
        if (selected != null) ...[
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _enqueueing || _downloadSource == null
                ? null
                : _enqueueSingle,
            child: const Text('下载'),
          ),
        ],
      ],
    );
  }

  Widget _buildEpisodeList(BuildContext context, EpisodeList episodeList) {
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: EpisodeMultiSelect(
              header: TextField(
                key: const Key('resolve_series_title'),
                controller: _titleController,
                decoration: const InputDecoration(
                  labelText: '剧名',
                  hintText: '请输入剧名，便于合并同季分集',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {}),
              ),
              episodeList: episodeList,
              onSelectionChanged: (episodes) =>
                  setState(() => _selectedEpisodes = episodes),
            ),
          ),
          FilledButton(
            onPressed:
                _enqueueing ||
                    _selectedEpisodes.isEmpty ||
                    _titleController.text.trim().isEmpty
                ? null
                : _enqueueEpisodes,
            child: const Text('下载'),
          ),
        ],
      ),
    );
  }

  Widget _buildNeedsBrowser(BuildContext context, String reason) {
    final onOpenBrowser = widget.onOpenBrowser;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('此站点需要在内置浏览中打开并登录后再解析。'),
        if (reason.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(reason, style: Theme.of(context).textTheme.bodySmall),
        ],
        const SizedBox(height: 24),
        if (onOpenBrowser != null) ...[
          FilledButton(onPressed: onOpenBrowser, child: const Text('打开内置浏览')),
          const SizedBox(height: 8),
        ],
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('返回'),
        ),
      ],
    );
  }
}
