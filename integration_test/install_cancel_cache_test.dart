import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' as archive;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:obtainium/providers/apps_provider.dart';

import 'e2e_helpers.dart';

const _installerChannel = MethodChannel('android_package_installer');
const _statusSuccess = 0;
const _statusAborted = 3;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a cancelled install keeps the download for a retry', (
    tester,
  ) async {
    if (await skipIfTV()) return;

    final apkBytes = await _fetchBytes('$e2eBaseUrl/testapp-v2.apk');
    final xapkBytes = _zipContaining('$e2eTestPackageId.apk', apkBytes);
    final served = <String, List<int>>{
      '/app.xapk': xapkBytes,
      '/app.zip': xapkBytes,
      '/app.apk': apkBytes,
    };
    var sendLength = true;
    var requests = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      requests++;
      final response = request.response;
      final bytes = served[request.uri.path]!;
      if (sendLength) {
        response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        response.contentLength = bytes.length;
      }
      response.add(bytes);
      unawaited(response.close().catchError((_) {}));
    });

    var installStatus = _statusAborted;
    var installAttempts = 0;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_installerChannel, (
      _,
    ) async {
      installAttempts++;
      return installStatus;
    });

    try {
      await clearAppData();
      await seedAppJson(
        appJson(
          id: e2eTestPackageId,
          name: 'E2E Cancelled',
          url: 'http://127.0.0.1:${server.port}/app.apk',
          latestVersion: '2',
          additionalSettings: const {'allowInsecure': true},
        ),
      );
      await launchApp(tester);
      await pumpUntil(tester, find.text('E2E Cancelled'));
      final appsProvider = readProvider<AppsProvider>();

      Iterable<File> keptFiles() => appsProvider.apkDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.split('/').last.startsWith(e2eTestPackageId));

      for (final file in keptFiles()) {
        file.deleteSync();
      }

      for (final path in served.keys) {
        void setVersion(String version) {
          final current = appsProvider.apps[e2eTestPackageId]!;
          current.app = current.app.copyWith(
            latestVersion: version,
            apkUrls: [
              MapEntry('universal', 'http://127.0.0.1:${server.port}$path'),
            ],
          );
        }

        Future<int> attemptInstall() async {
          requests = 0;
          installAttempts = 0;
          var done = false;
          final install = appsProvider
              .downloadAndInstallLatestApps([e2eTestPackageId], appContext)
              .whenComplete(() => done = true);
          await pumpUntilTrue(tester, () => done, reason: 'install of $path');
          await install;
          await pumpFor(tester, const Duration(milliseconds: 500));
          expect(installAttempts, 1, reason: '$path reached the installer');
          return requests;
        }

        installStatus = _statusAborted;
        sendLength = true;
        setVersion('2');
        expect(await attemptInstall(), 2, reason: '$path: probe + download');
        expect(keptFiles(), hasLength(1), reason: '$path kept after cancel');
        expect(await attemptInstall(), 1, reason: '$path: probe only');

        sendLength = false;
        setVersion('3');
        expect(
          await attemptInstall(),
          2,
          reason: '$path: a kept file is not reused for another version',
        );
        expect(keptFiles(), hasLength(1), reason: '$path: old file removed');

        installStatus = _statusSuccess;
        expect(await attemptInstall(), 1, reason: '$path: probe only');
        expect(keptFiles(), isEmpty, reason: '$path removed after success');
      }
    } finally {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _installerChannel,
        null,
      );
      await server.close(force: true);
    }

    restoreErrorWidgetBuilder();
  });
}

Future<Uint8List> _fetchBytes(String url) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(Uri.parse(url));
    final response = await request.close();
    final builder = BytesBuilder();
    await response.forEach(builder.add);
    return builder.takeBytes();
  } finally {
    client.close();
  }
}

Uint8List _zipContaining(String name, List<int> bytes) {
  final archiveFile = archive.Archive()
    ..addFile(archive.ArchiveFile(name, bytes.length, bytes));
  return Uint8List.fromList(archive.ZipEncoder().encode(archiveFile));
}
