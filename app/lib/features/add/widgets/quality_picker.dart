import 'package:material_ui/material_ui.dart';
import 'package:video_sniffing/engine/models/resolve_types.dart';

class QualityPicker extends StatelessWidget {
  const QualityPicker({
    super.key,
    required this.sources,
    required this.selected,
    required this.onSelected,
  });

  final List<ResourceCandidate> sources;
  final ResourceCandidate? selected;
  final ValueChanged<ResourceCandidate> onSelected;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('选择清晰度'),
        const SizedBox(height: 8),
        RadioGroup<ResourceCandidate>(
          groupValue: selected,
          onChanged: (value) {
            if (value != null) {
              onSelected(value);
            }
          },
          child: Column(
            children: sources
                .map(
                  (source) => RadioListTile<ResourceCandidate>(
                    title: Text(source.quality?.label ?? '原始画质'),
                    subtitle: source.quality?.bandwidth == null
                        ? null
                        : Text(
                            '${(source.quality!.bandwidth! / 1000).round()} kbps',
                          ),
                    value: source,
                  ),
                )
                .toList(),
          ),
        ),
      ],
    );
  }
}
