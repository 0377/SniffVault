import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_sniffing/bootstrap/windows_webview_bootstrap.dart';
import 'package:video_sniffing/features/browse/browse_webview.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_win_floating/webview_plugin.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const probe = MethodChannel('webview_sniff/cookies');
  const webview = MethodChannel('webview_win_floating');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() {
    messenger.setMockMethodCallHandler(probe, null);
    messenger.setMockMethodCallHandler(webview, null);
  });

  test('W10 missing runtime prevents browser startup', () async {
    messenger.setMockMethodCallHandler(probe, (call) async => false);
    expect(await bootstrapWindowsWebView('test-profile'), isFalse);
  }, skip: !Platform.isWindows);

  test(
    'W10 bootstrap registers platform and WebViewController constructs',
    () async {
      // Native plugin registration is covered separately by browse_test on Windows.
      messenger.setMockMethodCallHandler(probe, (call) async {
        expect(call.method, 'isWebView2Available');
        return true;
      });
      messenger.setMockMethodCallHandler(webview, (call) async => true);
      final tempDir = Directory.systemTemp.createTempSync('webview_w10_');
      try {
        final registered = await bootstrapWindowsWebView(tempDir.path);
        expect(registered, isTrue);
        expect(browseWebViewAvailable(), isTrue);

        expect(
          () => WebViewController.fromPlatformCreationParams(
            WindowsWebViewControllerCreationParams(
              userDataFolder: tempDir.path,
            ),
          ),
          returnsNormally,
        );
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    },
    skip: Platform.isWindows ? false : 'Windows only',
  );
}
