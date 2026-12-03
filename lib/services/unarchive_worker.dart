import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:http/http.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/installers/unarchive_installer.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/archive_bridge.dart';
import 'package:obtainium/providers/notifications_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:obtainium/utils/translation_loader.dart';

enum UnarchiveRejection { noEntry, trackOnly, disabled }

UnarchiveRejection? unarchiveRejectionFor(App? app) {
  if (app == null) return UnarchiveRejection.noEntry;
  if (app.settings.getBool('trackOnly')) return UnarchiveRejection.trackOnly;
  if (app.disabled) return UnarchiveRejection.disabled;
  return null;
}

bool hasUsableNetwork(List<ConnectivityResult> results) {
  if (results.isEmpty || results.contains(ConnectivityResult.none)) {
    return false;
  }
  return !(results.length == 1 && results.contains(ConnectivityResult.vpn));
}

UnarchivalStatus unarchivalStatusForError(Object error) {
  if (error is SocketException ||
      error is TimeoutException ||
      error is ClientException) {
    return UnarchivalStatus.noConnectivity;
  }
  return UnarchivalStatus.genericError;
}

Future<void> runUnarchiveWorker() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppLogger.init();
  await EasyLocalization.ensureInitialized();
  await TranslationLoader.load();
  final bridge = ArchiveBridge.instance;
  AppsProvider? appsProvider;
  NotificationsProvider? notificationsProvider;
  while (true) {
    final request = await bridge.nextUnarchiveRequest();
    if (request == null) break;
    AppLogger.info(
      'Unarchive request for ${request.packageName} (ID ${request.unarchiveId})',
    );
    try {
      if (appsProvider == null) {
        appsProvider = AppsProvider(isBg: true);
        appsProvider.installerOverride = UnarchiveInstaller(
          appsProvider.settingsProvider,
          bridge: bridge,
        );
        await appsProvider.loadApps();
        await appsProvider.settingsProvider.initializeSettings();
      }
      notificationsProvider ??= NotificationsProvider();
      await UnarchiveRequestHandler(
        request: request,
        appsProvider: appsProvider,
        notificationsProvider: notificationsProvider,
        bridge: bridge,
      ).run();
    } catch (e, stack) {
      AppLogger.error(
        e,
        stackTrace: stack,
        message: 'Unarchive worker failed for ${request.packageName}',
      );
      await bridge.reportUnarchivalStatus(
        request.unarchiveId,
        UnarchivalStatus.genericError,
      );
    }
  }
  AppLogger.info('Unarchive worker finished');
}

class UnarchiveRequestHandler {
  final UnarchiveRequest request;
  final AppsProvider appsProvider;
  final NotificationsProvider notificationsProvider;
  final ArchiveBridge bridge;
  final Future<List<ConnectivityResult>> Function() checkConnectivity;

  bool _statusReported = false;
  bool _sessionStarted = false;
  int? _lastProgress;

  UnarchiveRequestHandler({
    required this.request,
    required this.appsProvider,
    required this.notificationsProvider,
    required this.bridge,
    Future<List<ConnectivityResult>> Function()? checkConnectivity,
  }) : checkConnectivity =
           checkConnectivity ?? (() => Connectivity().checkConnectivity());

  String get _id => request.packageName;

  Future<void> _report(UnarchivalStatus status) async {
    _statusReported = true;
    AppLogger.info('Reporting unarchival status ${status.name} for $_id');
    await bridge.reportUnarchivalStatus(request.unarchiveId, status);
  }

  Future<void> run() async {
    ValueNotifier<double?>? progress;
    void onProgress() => _forwardProgress(progress?.value);
    try {
      if (!await bridge.isArchived(_id)) {
        AppLogger.info('$_id is no longer archived, nothing to restore');
        await _report(UnarchivalStatus.ok);
        return;
      }
      await appsProvider.loadApps(singleId: _id);
      final rejection = unarchiveRejectionFor(appsProvider.apps[_id]?.app);
      if (rejection != null) {
        AppLogger.warn('Cannot restore $_id: ${rejection.name}');
        await _report(UnarchivalStatus.genericError);
        return;
      }
      if (!hasUsableNetwork(await checkConnectivity())) {
        await _report(UnarchivalStatus.noConnectivity);
        return;
      }
      await appsProvider.checkUpdate(_id);
      var app = appsProvider.apps[_id]!.app;
      final apkUrl = await appsProvider.confirmAppFileUrl(app, null, false);
      if (apkUrl == null) throw NoAPKError();
      final urlIndex = app.apkUrls.indexWhere((e) => e.value == apkUrl.value);
      if (urlIndex >= 0 && urlIndex != app.preferredApkIndex) {
        app = app.copyWith(preferredApkIndex: urlIndex);
        appsProvider.apps[_id]!.app = app;
        await appsProvider.saveApps([app]);
      }
      final expectedBytes =
          app.apkSizeBytes ?? await _probeExpectedBytes(app, apkUrl.value);
      _statusReported = true;
      _sessionStarted = await bridge.beginUnarchiveSession(
        request,
        expectedBytes: expectedBytes,
      );
      if (!_sessionStarted) {
        AppLogger.warn('Not enough storage to restore $_id');
        return;
      }
      progress = appsProvider.apps[_id]?.downloadProgressNotifier;
      progress?.addListener(onProgress);
      final installed = await appsProvider.downloadAndInstallForUnarchive(_id);
      if (!installed) {
        throw ObtainiumError(tr('couldNotRestoreX', args: [app.finalName]));
      }
      AppLogger.info('Restored archived app $_id');
    } catch (e, stack) {
      AppLogger.error(e, stackTrace: stack, message: 'Could not restore $_id');
      if (!_statusReported) {
        await _report(unarchivalStatusForError(e));
        return;
      }
      if (_sessionStarted) await bridge.abandonUnarchiveSession(_id);
      await notificationsProvider.notify(
        UnarchiveFailedNotification(
          appsProvider.apps[_id]?.name ?? _id,
          e is MultiAppMultiError
              ? e.notificationErrorString()
              : e is ObtainiumError
              ? e.message
              : e.toString(),
          appId: _id,
        ),
      );
    } finally {
      progress?.removeListener(onProgress);
    }
  }

  Future<int> _probeExpectedBytes(App app, String apkUrlValue) async {
    try {
      final source = SourceProvider().getSource(
        app.url,
        overrideSource: app.overrideSource,
      );
      final urls = splitMultiApkUrl(
        apkUrlValue,
      ).where((u) => u.isNotEmpty && u != 'placeholder').toList();
      if (urls.isEmpty) return 0;
      return await probeApkDownloadSize(
            app,
            source,
            urls,
            enableCertificatePinning:
                appsProvider.settingsProvider.enableCertificatePinning,
          ) ??
          0;
    } catch (e) {
      AppLogger.info('Could not probe the download size of $_id: $e');
      return 0;
    }
  }

  void _forwardProgress(double? value) {
    if (value == null) return;
    final rounded = value.round();
    if (rounded == _lastProgress) return;
    _lastProgress = rounded;
    final installing = value < 0;
    unawaited(
      bridge.setUnarchiveProgress(
        _id,
        progress: installing ? null : (value / 100).clamp(0, 1).toDouble(),
        text: installing
            ? tr('installing')
            : tr('downloadingX', args: ['$rounded%']),
      ),
    );
  }
}
