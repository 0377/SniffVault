import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'support/app_ui_flow.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    const String.fromEnvironment('CINEMA_PHASE') == 'reopen'
        ? 'Resume the selected episode in a new process'
        : 'HLS variant, batch download and in-player episode switch',
    runQualityAndSeries,
    skip: !Platform.isWindows,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
