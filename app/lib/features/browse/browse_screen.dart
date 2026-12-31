import 'package:video_sniffing/providers/engine_repository.dart';
import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_sniffing/engine/engine_host.dart';
import 'package:video_sniffing/engine/models/resolve_types.dart';
import 'package:video_sniffing/features/add/resolve_wizard.dart';
import 'package:video_sniffing/features/browse/browse_chrome.dart';
import 'package:video_sniffing/features/browse/browse_load_error.dart';
import 'package:video_sniffing/features/browse/browse_unavailable_screen.dart';
import 'package:video_sniffing/features/browse/browse_url.dart';
import 'package:video_sniffing/features/browse/browse_webview.dart';
import 'package:video_sniffing/features/browse/hook_to_sniff.dart';
import 'package:video_sniffing/features/browse/sniff_candidate_list.dart';
import 'package:video_sniffing/features/browse/sniff_script.dart';
import 'package:video_sniffing/providers/batch_sniff_coordinator.dart';
import 'package:video_sniffing/providers/batch_sniff_parent_provider.dart';
import 'package:video_sniffing/providers/browse_resolve_provider.dart';
import 'package:video_sniffing/providers/browse_session.dart';
import 'package:video_sniffing/providers/device_profile.dart';
import 'package:video_sniffing/providers/download_coordinator.dart';
import 'package:video_sniffing/providers/engine_host_provider.dart';
import 'package:video_sniffing/bootstrap/windows_webview_bootstrap.dart';
import 'package:video_sniffing/providers/settings_provider.dart';
import 'package:video_sniffing/providers/tasks_provider.dart';
import 'package:video_sniffing/providers/webview_bootstrap_provider.dart';
import 'package:video_sniffing/ui/error_presenter.dart';
import 'package:video_sniffing/ui/loading_overlay.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_win_floating/webview_plugin.dart';

class BrowseScreen extends ConsumerStatefulWidget {
  const BrowseScreen({super.key, this.session, this.webViewAvailable});

  final BrowseSession? session;
  final bool? webViewAvailable;

  @override
  ConsumerState<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends ConsumerState<BrowseScreen> {
  String? _appliedRawUrl;
  Uri? _pendingLoadUrl;
  WebViewController? _controller;
  String? _loadError;
  String? _lastMainFrameUrl;
  String? _appliedUserAgent;
  bool _pageLoading = false;
  bool? _floatingVisible;
  bool _resolving = false;
  bool _canGoBack = false;
  bool _canGoForward = false;
  bool _batchSniffStarted = false;
  int? _batchSniffCurrent;
  int? _batchSniffTotal;
  BrowseSession? _batchSniffSession;
  BatchSniffCoordinator? _batchCoordinator;

  @override
  void dispose() {
    if (_batchSniffStarted) {
      _batchCoordinator?.cancel();
      ref.read(batchSniffParentIdProvider.notifier).state = null;
    }
    _setFloatingVisibility(false);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _maybeStartBatchSniff(),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final raw = GoRouterState.of(context).uri.queryParameters['url'];
    if (raw == _appliedRawUrl) {
      return;
    }
    _appliedRawUrl = raw;
    final parsed = raw == null ? null : parseBrowseUrl(raw);
    final session = _resolvedSession(watch: false);
    if (parsed == null) {
      session.applyRouteUrl(raw);
      return;
    }
    _pendingLoadUrl = parsed;
    session.applyRouteUrl(raw);
    if (_controller != null) {
      _loadUrl(parsed);
    }
  }

  BrowseSession _resolvedSession({required bool watch}) {
    final injected = widget.session;
    if (injected != null) {
      return injected;
    }
    return watch
        ? ref.watch(browseSessionProvider)
        : ref.read(browseSessionProvider);
  }

  void _applyUserAgent(WebViewController controller, String? userAgent) {
    if (userAgent == null ||
        userAgent.isEmpty ||
        userAgent == _appliedUserAgent) {
      return;
    }
    _appliedUserAgent = userAgent;
    controller.setUserAgent(userAgent);
  }

  WebViewController _createWebViewController() {
    if (Platform.isWindows) {
      final path = windowsWebViewUserDataPath;
      if (path != null && path.isNotEmpty) {
        return WebViewController.fromPlatformCreationParams(
          WindowsWebViewControllerCreationParams(
            userDataFolder: path,
            suspendDuringDeactive: false,
          ),
        );
      }
    }
    return WebViewController();
  }

  // A native WebView2 window is not clipped by Flutter's Offstage widget.
  void _setFloatingVisibility(bool visible) {
    final platform = _controller?.platform;
    if (platform is! WindowsPlatformWebViewController ||
        _floatingVisible == visible) {
      return;
    }
    _floatingVisible = visible;
    unawaited(platform.controller.setVisibility(visible));
  }

  void _ensureController(BrowseSession session, String? userAgent) {
    if (_controller != null) {
      _applyUserAgent(_controller!, userAgent);
      return;
    }
    final controller = _createWebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        sniffChannelName,
        onMessageReceived: (message) => _onJsMessage(session, message.message),
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            if (request.isMainFrame) {
              _onMainFrameNavigation(session, request.url);
            }
            return NavigationDecision.navigate;
          },
          onPageStarted: (url) {
            _onMainFrameNavigation(session, url);
            if (mounted) {
              setState(() {
                _loadError = null;
                _pageLoading = true;
              });
            }
          },
          onPageFinished: (url) async {
            if (!mounted ||
                url == 'about:blank' ||
                Uri.tryParse(url) != session.currentUrl) {
              return;
            }
            if (url == _lastMainFrameUrl ||
                url == _pendingLoadUrl?.toString()) {
              setState(() => _pageLoading = false);
            }
            try {
              await _controller?.runJavaScript(
                sniffScriptForNavigation(session.navigationId),
              );
            } catch (_) {}
            await _refreshHistoryButtons();
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == false) {
              return;
            }
            if (mounted) {
              setState(() => _loadError = error.description);
            }
          },
        ),
      );
    _applyUserAgent(controller, userAgent);
    _controller = controller;
    final pending =
        _pendingLoadUrl ?? session.pendingLoadUrl ?? session.currentUrl;
    if (pending != null) {
      _pageLoading = true;
      controller.loadRequest(pending);
    }
  }

  void _onJsMessage(BrowseSession session, String message) {
    if (!mounted) return;
    final request = hookRequestFromJsMessage(
      message,
      pageUrl: session.currentUrl?.toString(),
      navigationId: session.navigationId,
    );
    if (request == null) {
      return;
    }
    session.onHookEvent(hookToSniffEvent(request));
  }

  void _onMainFrameNavigation(BrowseSession session, String url) {
    if (url.isEmpty || url.toLowerCase() == 'about:blank') {
      return;
    }
    if (url == _lastMainFrameUrl) {
      return;
    }
    _lastMainFrameUrl = url;
    final uri = Uri.tryParse(url);
    if (uri == null) {
      return;
    }
    session.onTopLevelNavigation(uri);
    session.onHookEvent(
      hookToSniffEvent(HookRequest(url: url, pageUrl: url, isMainFrame: true)),
    );
    if (mounted) {
      setState(() => _pendingLoadUrl = uri);
    }
  }

  Future<void> _loadUrl(Uri uri) async {
    if (!mounted) {
      return;
    }
    setState(() {
      _pendingLoadUrl = uri;
      _pageLoading = true;
      _loadError = null;
    });
    try {
      await _controller?.loadRequest(uri);
    } catch (error) {
      if (mounted) {
        setState(() => _loadError = error.toString());
      }
    }
  }

  Future<void> _loadUrlForBatchSniff(Uri uri) async {
    if (!mounted) {
      return;
    }
    final session = _batchSniffSession;
    if (session == null) {
      return;
    }
    session.onTopLevelNavigation(uri);
    _lastMainFrameUrl = uri.toString();
    await _loadUrl(uri);
  }

  void _maybeStartBatchSniff() {
    if (_batchSniffStarted || widget.session != null) {
      return;
    }
    final parentId = ref.read(batchSniffParentIdProvider);
    if (parentId == null) {
      return;
    }
    _batchSniffStarted = true;
    _batchSniffSession = ref.read(browseSessionProvider);
    final coordinator = ref.read(batchSniffCoordinatorProvider);
    _batchCoordinator = coordinator;
    unawaited(
      coordinator
          .start(
            parentId: parentId,
            loadUrl: _loadUrlForBatchSniff,
            onProgress: (current, total) {
              if (mounted) {
                setState(() {
                  _batchSniffCurrent = current;
                  _batchSniffTotal = total;
                });
              }
            },
            onComplete: () {
              if (mounted) {
                _finishBatchSniff();
              }
            },
          )
          .onError<EngineException>((error, _) {
            if (mounted && _batchCoordinator == coordinator) {
              _showEngineError(error);
              _finishBatchSniff();
            }
          }),
    );
  }

  void _cancelBatchSniff() {
    _batchCoordinator?.cancel();
    _finishBatchSniff();
  }

  void _finishBatchSniff() {
    if (!mounted) {
      return;
    }
    setState(() {
      _batchSniffStarted = false;
      _batchSniffCurrent = null;
      _batchSniffTotal = null;
      _batchSniffSession = null;
      _batchCoordinator = null;
    });
    ref.read(batchSniffParentIdProvider.notifier).state = null;
    ref.invalidate(taskSnapshotProvider);
    ref.invalidate(tasksProvider);
    if (context.mounted) {
      context.go('/tasks');
    }
  }

  bool get _batchSniffActive =>
      _batchSniffStarted &&
      _batchSniffCurrent != null &&
      _batchSniffTotal != null;

  Future<void> _stopLoad() async {
    try {
      await _controller?.runJavaScript('window.stop();');
      if (mounted) setState(() => _pageLoading = false);
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadError = '无法停止加载，请重试';
          _pageLoading = false;
        });
      }
    }
  }

  Future<void> _retryLoad() async {
    setState(() => _loadError = null);
    final controller = _controller;
    if (controller == null) {
      return;
    }
    final uri = _pendingLoadUrl ?? _resolvedSession(watch: false).currentUrl;
    try {
      if (uri != null) {
        _resolvedSession(watch: false).onTopLevelNavigation(uri);
        await _loadUrl(uri);
      } else {
        await controller.reload();
      }
    } catch (error) {
      if (mounted) {
        setState(() => _loadError = error.toString());
      }
    }
  }

  Future<void> _refreshHistoryButtons() async {
    final controller = _controller;
    if (controller == null) {
      return;
    }
    final back = await controller.canGoBack();
    final forward = await controller.canGoForward();
    if (!mounted) {
      return;
    }
    if (back != _canGoBack || forward != _canGoForward) {
      setState(() {
        _canGoBack = back;
        _canGoForward = forward;
      });
    }
  }

  Future<T> _withLoading<T>(Future<T> Function() action) async {
    setState(() => _resolving = true);
    try {
      return await LoadingOverlay.run(context, action);
    } finally {
      if (mounted) setState(() => _resolving = false);
    }
  }

  Future<void> _onResolvePage() async {
    final session = _resolvedSession(watch: false);
    session.currentUrl ??= _pendingLoadUrl;
    if (session.currentUrl == null) {
      return;
    }
    try {
      final navigation = session.navigationId;
      await _withLoading(session.resolveThisPage);
      if (!mounted || navigation != session.navigationId) {
        return;
      }
      final outcome = session.outcome;
      if (outcome == null) {
        return;
      }
      ref.read(browseResolveProvider.notifier).state = BrowseResolveArgs(
        outcome: outcome.outcome,
        auth: session.auth,
        posterUrl: outcome.posterUrl,
      );
      context.push('/browse/wizard');
    } on EngineException catch (e) {
      _showEngineError(e);
    }
  }

  Future<void> _onSelectCandidate(ResourceCandidate candidate) async {
    final session = _resolvedSession(watch: false);
    session.currentUrl ??= _pendingLoadUrl;
    if (session.currentUrl == null) {
      return;
    }
    try {
      final page = session.currentUrl;
      final navigation = session.navigationId;
      await _withLoading(session.refreshAuth);
      if (!mounted ||
          session.currentUrl != page ||
          session.navigationId != navigation) {
        return;
      }
      ref.read(browseResolveProvider.notifier).state = BrowseResolveArgs(
        outcome: ResolveOutcomeCandidates([candidate]),
        auth: session.auth,
        posterUrl: session.outcome?.posterUrl,
      );
      context.push('/browse/wizard');
    } on EngineException catch (e) {
      _showEngineError(e);
    }
  }

  void _showEngineError(EngineException e) {
    final message = presentEngineError(e);
    if (message != null && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(batchSniffParentIdProvider, (previous, next) {
      if (next != null) {
        _maybeStartBatchSniff();
      }
    });
    final tvAsync = ref.watch(isTelevisionProvider);
    if (!tvAsync.hasValue) {
      return const Scaffold(body: SizedBox.shrink());
    }
    if (tvAsync.requireValue) {
      return const BrowseUnavailableScreen();
    }
    if (!(widget.webViewAvailable ?? browseWebViewAvailable())) {
      return const BrowseUnavailableScreen(message: '此平台尚未提供内置浏览');
    }
    final bootstrapReady = ref.watch(webviewBootstrapReadyProvider);
    if (!bootstrapReady) {
      return BrowseUnavailableScreen(
        message: '此设备无法启动内置浏览',
        detail: '请安装 Microsoft Edge WebView2 Runtime 后重试。',
        helpUrl: Uri.parse(
          'https://developer.microsoft.com/microsoft-edge/webview2/',
        ),
      );
    }
    final session = _resolvedSession(watch: true);
    String? userAgent;
    if (widget.session == null) {
      final ua = ref.watch(settingsProvider).userAgent;
      if (ua != null && ua.isNotEmpty) {
        userAgent = ua;
      }
    }
    _ensureController(session, userAgent);
    final address =
        _pendingLoadUrl?.toString() ?? session.currentUrl?.toString();
    final controller = _controller;
    final batchSniffActive = _batchSniffActive;
    final showView =
        !Platform.isWindows ||
        (TickerMode.valuesOf(context).enabled &&
            ModalRoute.isCurrentOf(context) != false &&
            !_resolving);
    _setFloatingVisibility(showView && _loadError == null);
    return PopScope(
      canPop: !batchSniffActive,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && batchSniffActive) {
          _cancelBatchSniff();
        }
      },
      child: Scaffold(
        body: Column(
          children: [
            BrowseChrome(
              url: address,
              navigationEnabled: !batchSniffActive,
              resolveEnabled:
                  !_pageLoading && _loadError == null && !batchSniffActive,
              canGoBack: _canGoBack,
              canGoForward: _canGoForward,
              onSubmit: (uri) {
                session.applyRouteUrl(uri.toString());
                _loadUrl(uri);
              },
              onBack: () => _controller?.goBack(),
              onForward: () => _controller?.goForward(),
              onReload: _retryLoad,
              onStop: _pageLoading && !batchSniffActive && _loadError == null
                  ? _stopLoad
                  : null,
              onResolvePage: _onResolvePage,
            ),
            if (batchSniffActive)
              Material(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '正在嗅探（$_batchSniffCurrent/$_batchSniffTotal）…',
                          key: const Key('batch_sniff_progress'),
                        ),
                      ),
                      TextButton(
                        key: const Key('batch_sniff_cancel'),
                        onPressed: _cancelBatchSniff,
                        child: const Text('取消'),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: _loadError != null
                  ? BrowseLoadError(message: _loadError!, onRetry: _retryLoad)
                  : controller == null || !showView
                  ? const SizedBox.shrink()
                  : WebViewWidget(controller: controller),
            ),
            if (!batchSniffActive &&
                session.candidates.isNotEmpty &&
                MediaQuery.viewInsetsOf(context).bottom == 0)
              Material(
                color: Theme.of(context).colorScheme.surfaceContainer,
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
                ),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: SniffCandidateList(
                      candidates: session.candidates,
                      onSelect: _onSelectCandidate,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class BrowseWizardPage extends ConsumerWidget {
  const BrowseWizardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final args = ref.watch(browseResolveProvider);
    if (args == null) {
      return Scaffold(appBar: AppBar(), body: const SizedBox.shrink());
    }
    final repo = ref.watch(engineRepositoryProvider);
    final settings = ref.watch(settingsProvider);
    final opts = ResolveOptions(
      cookies: args.auth?.cookies,
      referer: args.auth?.referer,
      pageUrl: args.auth?.referer,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('确认下载')),
      body: ResolveWizard(
        outcome: args.outcome,
        posterUrl: args.posterUrl,
        auth: args.auth,
        defaultQualityLabel: settings.defaultQualityLabel,
        resolveHls: (url) => repo.resolveUrl(url, opts: opts),
        enqueueSingle: repo.enqueueSingleAsync,
        enqueueEpisodes: repo.enqueueEpisodesAsync,
        onEnqueue: (_) async {
          ref.invalidate(taskSnapshotProvider);
          ref.invalidate(tasksProvider);
          ref.read(downloadCoordinatorProvider).ensureDownloads();
          if (!context.mounted) {
            return;
          }
          context.go('/tasks');
        },
      ),
    );
  }
}
