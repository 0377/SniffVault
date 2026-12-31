import 'package:flutter_test/flutter_test.dart';
import 'package:video_sniffing/features/player/player_controller.dart';

void main() {
  test('seeks clamp and finished videos restart at zero', () {
    expect(seekTarget(1000, -10000, 60000), 0);
    expect(seekTarget(59000, 10000, 60000), 60000);
    expect(resumeAt(60000, 60000), 0);
    expect(resumeAt(21000, null), 21000);
  });
  test('background save does not lock later saves or invent progress', () {
    final saved = <int>[];
    final progress = PlaybackProgress(12000);
    progress.save(0, saved.add);
    progress.save(12000, saved.add);
    expect(saved, isEmpty);
    progress.save(18000, saved.add);
    progress.save(18000, saved.add);
    progress.save(26000, saved.add);
    progress.save(9000, saved.add);
    expect(saved, [18000, 26000, 9000]);
  });
}
