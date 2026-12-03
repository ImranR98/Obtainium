import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/providers/archive_bridge.dart';

import 'e2e_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('shows an archived app as archived with a restore action', (
    tester,
  ) async {
    if (!e2eRunArchive) {
      markTestSkipped(
        'Needs the runner\'s setup on Android 15+: $e2eArchivePackageId '
        'installed with Obtainium as its installer and then archived. Run '
        '"./tool/e2e.sh", or re-run flutter test with '
        '--dart-define=E2E_RUN_ARCHIVE=true',
      );
      return;
    }
    if (!await ArchiveBridge.instance.isArchived(e2eArchivePackageId)) {
      markTestSkipped(
        'Archive $e2eArchivePackageId first (the runner does this), e.g. '
        'adb shell pm archive $e2eArchivePackageId',
      );
      return;
    }
    if (await skipIfTV()) return;

    await clearAppData();
    await seedAppJson(
      appJson(
        id: e2eArchivePackageId,
        name: 'E2E Archive App',
        url: '$e2eBaseUrl/archiveapp-v2.apk',
        installedVersion: '1',
        latestVersion: '2',
        apkUrls: [
          ['archiveapp-v2.apk', '$e2eBaseUrl/archiveapp-v2.apk'],
        ],
        additionalSettings: const {'allowInsecure': true, 'trackOnly': false},
      ),
    );
    await launchApp(tester);
    await pumpUntil(tester, find.text('E2E Archive App'));

    expect(find.text('Archived'), findsOneWidget);
    expect(find.byIcon(Icons.system_update_alt_rounded), findsNothing);

    await tester.tap(find.text('E2E Archive App'));
    await pumpUntil(tester, find.text('Restore'));

    expect(find.byIcon(Icons.unarchive_outlined), findsOneWidget);
    expect(find.textContaining('Archived'), findsWidgets);
    expect(find.text('Update'), findsNothing);
    expect(find.byIcon(Icons.archive_outlined), findsNothing);

    restoreErrorWidgetBuilder();
  });
}
