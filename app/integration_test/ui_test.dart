import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/app_ui_flow.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const headless = bool.fromEnvironment('INTEGRATION_SKIP_PLAYER');
  testWidgets(
    headless
        ? 'U1-U2 download and reopen saved progress'
        : 'U1-U3 app smoke flow',
    (tester) async {
      await runAppUiSmokeFlow(tester, headless: headless);
      if (headless) expect(find.text('继续播放'), findsOneWidget);
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
