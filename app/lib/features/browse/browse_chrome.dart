import 'package:material_ui/material_ui.dart';
import 'package:video_sniffing/features/browse/browse_url.dart';

class BrowseChrome extends StatefulWidget {
  const BrowseChrome({
    super.key,
    this.canGoBack = false,
    this.canGoForward = false,
    this.resolveEnabled = true,
    this.navigationEnabled = true,
    this.url,
    this.onSubmit,
    this.onBack,
    this.onForward,
    this.onReload,
    this.onStop,
    this.onResolvePage,
  });

  final bool canGoBack;
  final bool canGoForward;
  final bool resolveEnabled;
  final bool navigationEnabled;
  final String? url;
  final ValueChanged<Uri>? onSubmit;
  final VoidCallback? onBack;
  final VoidCallback? onForward;
  final VoidCallback? onReload, onStop;
  final VoidCallback? onResolvePage;

  @override
  State<BrowseChrome> createState() => _BrowseChromeState();
}

class _BrowseChromeState extends State<BrowseChrome> {
  late final TextEditingController _urlController;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: widget.url ?? '');
  }

  @override
  void didUpdateWidget(BrowseChrome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.url != oldWidget.url &&
        widget.url != null &&
        widget.url != _urlController.text) {
      _urlController.text = widget.url!;
    }
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  bool get _editingAddress => _urlController.text.trim() != (widget.url ?? '');

  bool get _canResolve {
    if (!widget.resolveEnabled) {
      return false;
    }
    final url = _urlController.text.trim();
    if (url.isEmpty || url.toLowerCase() == 'about:blank') {
      return false;
    }
    return true;
  }

  void _submit(String raw) {
    if (!widget.navigationEnabled) return;
    final error = browseUrlError(raw);
    setState(() => _errorMessage = error);
    if (error != null) {
      return;
    }
    final uri = parseBrowseUrl(raw);
    if (uri == null) {
      return;
    }
    widget.onSubmit?.call(uri);
  }

  @override
  Widget build(BuildContext context) {
    final errorColor = Theme.of(context).colorScheme.error;
    final compact = MediaQuery.sizeOf(context).width < 600;
    final address = TextField(
      enabled: widget.navigationEnabled,
      key: const Key('browse_url_field'),
      controller: _urlController,
      keyboardType: TextInputType.url,
      textInputAction: TextInputAction.go,
      decoration: const InputDecoration(
        prefixIcon: Icon(Icons.language, size: 18),
        hintText: '地址',
        isDense: true,
      ),
      onChanged: (_) => setState(() => _errorMessage = null),
      onSubmitted: _submit,
    );
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (compact)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: address,
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
            child: Row(
              children: [
                IconButton(
                  tooltip: '后退',
                  onPressed: widget.navigationEnabled && widget.canGoBack
                      ? widget.onBack
                      : null,
                  icon: const Icon(Icons.arrow_back),
                ),
                IconButton(
                  tooltip: '前进',
                  onPressed: widget.navigationEnabled && widget.canGoForward
                      ? widget.onForward
                      : null,
                  icon: const Icon(Icons.arrow_forward),
                ),
                IconButton(
                  tooltip: widget.onStop == null ? '刷新' : '停止加载',
                  onPressed: widget.navigationEnabled
                      ? widget.onStop ?? widget.onReload
                      : null,
                  icon: Icon(
                    widget.onStop == null ? Icons.refresh : Icons.close,
                  ),
                ),
                if (!compact) Expanded(child: address),
                const SizedBox(width: 8),
                Flexible(
                  fit: FlexFit.loose,
                  flex: compact ? 1 : 0,
                  child: Align(
                    alignment: Alignment.centerRight,
                    widthFactor: compact ? null : 1,
                    child: FilledButton(
                      key: const Key('browse_resolve_page'),
                      onPressed: !widget.navigationEnabled
                          ? null
                          : _editingAddress
                          ? () => _submit(_urlController.text)
                          : _canResolve
                          ? widget.onResolvePage
                          : null,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(_editingAddress ? '打开' : '解析本页'),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_errorMessage != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(_errorMessage!, style: TextStyle(color: errorColor)),
            ),
        ],
      ),
    );
  }
}
