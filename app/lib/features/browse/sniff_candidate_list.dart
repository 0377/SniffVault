import '../candidate_label.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_sniffing/engine/models/resolve_types.dart';

class SniffCandidateList extends StatefulWidget {
  const SniffCandidateList({
    super.key,
    required this.candidates,
    required this.onSelect,
  });

  final List<ResourceCandidate> candidates;
  final ValueChanged<ResourceCandidate> onSelect;

  @override
  State<SniffCandidateList> createState() => _SniffCandidateListState();
}

class _SniffCandidateListState extends State<SniffCandidateList> {
  bool expanded = true;
  @override
  Widget build(BuildContext context) {
    final candidates = widget.candidates;
    if (candidates.isEmpty) return const SizedBox.shrink();
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .35,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () => setState(() => expanded = !expanded),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '嗅探候选 ${candidates.length}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
                  Icon(
                    expanded ? Icons.expand_more : Icons.expand_less,
                    semanticLabel: expanded ? '收起候选' : '展开候选',
                  ),
                ],
              ),
            ),
          ),
          if (expanded)
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount: candidates.length,
                itemBuilder: (_, index) {
                  final candidate = candidates[index];
                  return ListTile(
                    leading: const Icon(Icons.video_file_outlined),
                    trailing: const Icon(Icons.chevron_right),
                    title: Text(
                      candidateLabel(candidate),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => widget.onSelect(candidate),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
