import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:obtainium/core/logging/app_log_db.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/pages/logs.dart';
import 'package:sqflite/sqflite.dart';

import 'e2e_helpers.dart';

/// Opens the logs page when the database holds an entry that is larger than
/// an Android cursor window (#3651).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('app logs open with an oversized entry', (tester) async {
    if (await skipIfTV()) return;

    await clearAppData();
    await launchApp(tester);
    await AppLogger.clearLogs();
    final db = await openDatabase('logs.db');
    await db.insert('logs', {
      'level': AppLogLevel.warning.index,
      'message': 'oversized ${'x' * (3 * 1024 * 1024)}',
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    });

    await pumpUntil(tester, find.byTooltip('Settings'));
    await tester.tap(find.byTooltip('Settings'));
    await pumpUntil(tester, find.text('App logs'));
    await tester.tap(find.text('App logs'));
    await pumpUntil(tester, find.byType(LogsPage));
    await pumpUntil(tester, find.textContaining('oversized'));

    await AppLogger.clearLogs();
    restoreErrorWidgetBuilder();
  });
}
