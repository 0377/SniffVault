import '../engine/models/resolve_types.dart';

/// Display a useful source without the user info, query or fragment. The
/// original candidate stays intact for download and quality selection.
String candidateLabel(ResourceCandidate candidate) {
  final title = candidate.title?.trim();
  if (title != null && title.isNotEmpty && !title.contains('://')) return title;
  final uri = Uri.tryParse(candidate.url);
  if (uri == null || !uri.hasAuthority) {
    return candidate.kind.jsonValue.toUpperCase();
  }
  return uri.removeFragment().replace(userInfo: '').toString().split('?').first;
}
