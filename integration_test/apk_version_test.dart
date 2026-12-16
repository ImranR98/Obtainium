import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/app_list_tile.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/source_provider.dart';

import 'e2e_helpers.dart';

class _RangeServer {
  _RangeServer._(this._server, this.bytes, {required this.supportsRange});

  final HttpServer _server;
  final Uint8List bytes;
  final bool supportsRange;

  static Future<_RangeServer> start(
    Uint8List bytes, {
    bool supportsRange = true,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final result = _RangeServer._(server, bytes, supportsRange: supportsRange);
    server.listen(result._handle);
    return result;
  }

  String get url => 'http://127.0.0.1:${_server.port}/app.apk';

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    final range = request.headers.value(HttpHeaders.rangeHeader);
    if (!supportsRange || range == null) {
      response.contentLength = bytes.length;
      response.add(bytes);
      await response.close();
      return;
    }
    final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range);
    if (match == null) {
      response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      await response.close();
      return;
    }
    final start = int.parse(match.group(1)!);
    final requestedEnd = int.parse(match.group(2)!);
    if (start < 0 || start >= bytes.length) {
      response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      await response.close();
      return;
    }
    final end = requestedEnd < bytes.length ? requestedEnd : bytes.length - 1;
    response.statusCode = HttpStatus.partialContent;
    response.headers.set(
      HttpHeaders.contentRangeHeader,
      'bytes $start-$end/${bytes.length}',
    );
    response.contentLength = end - start + 1;
    response.add(Uint8List.sublistView(bytes, start, end + 1));
    await response.close();
  }

  Future<void> close() => _server.close(force: true);
}

Future<Uint8List> _fetchBytes(String url) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(Uri.parse(url));
    final response = await request.close();
    if (response.statusCode != 200) {
      throw StateError('Failed to fetch $url: ${response.statusCode}');
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  } finally {
    client.close(force: true);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('reads a real APK version and reports auto-disable', (
    tester,
  ) async {
    if (await skipIfTV()) return;
    if (!await serverReachable('testapp-v2.apk')) {
      markTestSkipped(
        'Local e2e server not reachable at $e2eBaseUrl; run ./tool/e2e.sh',
      );
      return;
    }

    final apk = await _fetchBytes('$e2eBaseUrl/testapp-v2.apk');
    final rangeServer = await _RangeServer.start(apk);

    await clearAppData();
    await launchApp(tester);

    final sourceProvider = SourceProvider();
    final source = sourceProvider.getSource(
      rangeServer.url,
      overrideSource: 'DirectAPKLink',
    );
    final successSettings = <String, dynamic>{
      'allowInsecure': true,
      'defaultPseudoVersioningMethod': 'partialAPKHash',
    };
    final details = await source.getLatestAPKDetails(
      rangeServer.url,
      successSettings,
    );
    expect(details.version, '2');
    expect(successSettings[extractVersionFromApkSetting], isTrue);
    expect(successSettings[latestVersionIsPseudoSetting], isFalse);

    await rangeServer.close();
    final noRangeServer = await _RangeServer.start(apk, supportsRange: false);
    final fallbackSettings = <String, dynamic>{
      'allowInsecure': true,
      'defaultPseudoVersioningMethod': 'partialAPKHash',
    };
    final fallbackSource = sourceProvider.getSource(
      noRangeServer.url,
      overrideSource: 'DirectAPKLink',
    );
    final fallbackDetails = await fallbackSource.getLatestAPKDetails(
      noRangeServer.url,
      fallbackSettings,
    );
    expect(fallbackDetails.version, matches(RegExp(r'^[0-9a-f]{8}$')));
    expect(fallbackSettings[extractVersionFromApkSetting], isTrue);
    expect(fallbackSettings[versionSourceSetting], 'apk');
    expect(fallbackSettings[latestVersionIsPseudoSetting], isTrue);
    expect(
      autoDisabledSettingNotices(
        fallbackSettings,
      )[extractVersionFromApkSetting],
      'rangeUnsupported',
    );

    final app = await sourceProvider.getApp(
      fallbackSource,
      noRangeServer.url,
      fallbackSettings,
    );
    expect(app.additionalSettings[versionSourceSetting], 'apk');
    expect(app.settings.getBool(extractVersionFromApkSetting), isTrue);
    expect(autoDisabledSettingNotices(app.additionalSettings), isNotEmpty);
    final appsProvider = readProvider<AppsProvider>();
    await appsProvider.saveApps([app], onlyIfExists: false);
    expect(
      activeAutoDisabledSettingNotices(appsProvider.apps[app.id]!.app),
      isNotEmpty,
    );

    await pumpUntil(tester, find.byType(AppListTile));
    await tester.tap(find.byType(AppListTile).first);
    await pumpUntil(tester, find.text("Can't read version from APK"));
    expect(find.text('Using Partial APK hash as a fallback.'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Switch to pseudo-version only'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.edit).first);
    await pumpUntil(tester, find.text('Version from APK'));
    expect(find.text('Version source'), findsOneWidget);
    expect(find.text("If the APK version can't be read"), findsOneWidget);
    expect(find.text('Reconcile with installed app'), findsNothing);
    expect(
      find.text("Can't read version from APK").hitTestable(),
      findsOneWidget,
    );
    final switchToPseudo = find
        .text('Switch to pseudo-version only')
        .hitTestable();
    await tester.ensureVisible(switchToPseudo);
    await tester.tap(switchToPseudo);
    await pumpFor(tester, const Duration(milliseconds: 500));
    expect(
      find.text("Can't read version from APK").hitTestable(),
      findsNothing,
    );
    await tester.tap(find.byTooltip('Back').last);
    await pumpFor(tester, const Duration(seconds: 2));
    expect(
      activeAutoDisabledSettingNotices(appsProvider.apps[app.id]!.app),
      isEmpty,
    );
    expect(
      appsProvider.apps[app.id]!.app.additionalSettings[versionSourceSetting],
      'pseudo',
    );

    await noRangeServer.close();
    restoreErrorWidgetBuilder();
  });
}
