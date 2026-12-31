import 'dart:io';

import 'package:video_sniffing/bootstrap/windows_webview_bootstrap.dart';

final _testProfile = Directory.systemTemp.createTemp('sniff_webview_');

/// Mirrors Windows bootstrap from [main] before integration test `runApp`.
Future<bool> bootstrapWebViewForIntegrationTest() async {
  if (!Platform.isWindows) {
    return true;
  }
  return bootstrapWindowsWebViewFromProfile((await _testProfile).path);
}
