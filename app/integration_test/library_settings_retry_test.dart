import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:video_sniffing/engine/engine_host.dart';
import 'package:video_sniffing/engine/models/task_status.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('U11d retry failed task with new url via EngineHost', (
    tester,
  ) async {
    final dataDir = Directory.systemTemp.createTempSync('u11d');
    const taskId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
    const newUrl = 'https://new.example/good.mp4';
    final dbPath = '${dataDir.path}/tasks.db';

    // Dart and the engine bundle separate SQLite libraries. Close each owner
    // before the other opens the WAL database, including during fixture setup.
    final bootstrap = await EngineHost.open(dataDir.path);
    bootstrap.dispose();
    final db = sqlite3.open(dbPath);
    try {
      db.execute('''
INSERT INTO download_tasks (
  id, parent_id, season, title, source_url, quality_label, status,
  progress_bytes, total_bytes, error_message, output_path,
  library_item_id, episode_index, created_at_ms, updated_at_ms,
  cookie_header, referer, resolved_media_url, poster_url,
  checkpoint_json
) VALUES (
  '$taskId', NULL, NULL, 'u11d', 'https://old.example/bad.mp4', NULL, 'failed',
  100, 200, 'http error', NULL,
  NULL, NULL, 1, 1,
  NULL, NULL, 'https://cdn.example/old.m3u8', NULL,
  '{"media_url":"https://cdn.example/old.m3u8"}'
);
''');
    } finally {
      db.close();
    }

    final host = await EngineHost.open(dataDir.path);
    try {
      host.retryTask(taskId, newUrl: newUrl);
      final task = host.listTasks().firstWhere((t) => t.id == taskId);
      expect(task.status, TaskStatus.queued);
      expect(task.sourceUrl, newUrl);
      expect(task.resolvedMediaUrl, isNull);
      expect(task.progressBytes, 0);
    } finally {
      host.dispose();
    }

    final persisted = sqlite3.open(dbPath, mode: OpenMode.readOnly);
    try {
      final row = persisted.select(
        'SELECT status, source_url, checkpoint_json FROM download_tasks WHERE id=?',
        [taskId],
      ).single;
      expect(row['status'], 'queued');
      expect(row['source_url'], newUrl);
      expect(row['checkpoint_json'], isNull);
    } finally {
      persisted.close();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
