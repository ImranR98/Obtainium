import 'package:obtainium/providers/settings_provider.dart';

const int minDeepLinkUpdateIntervalMinutes = 15;
const int maxDeepLinkUpdateIntervalMinutes = 43200;

enum DeepLinkChange { settings, install }

enum DeepLinkParseErrorKind { unknown, invalidInput }

class DeepLinkParseException implements Exception {
  final DeepLinkParseErrorKind kind;
  final String message;

  const DeepLinkParseException(this.kind, this.message);

  @override
  String toString() => message;
}

enum DeepLinkSettingsSection { installer, background, updates }

class DeepLinkUpdateRequest {
  final bool isAll;
  final bool forceAll;
  final bool autoInstall;
  final bool silentOnly;
  final List<String> specificIds;

  const DeepLinkUpdateRequest({
    required this.isAll,
    required this.forceAll,
    required this.autoInstall,
    required this.silentOnly,
    required this.specificIds,
  });

  bool get hasSpecificIds => !isAll && specificIds.isNotEmpty;
}

class DeepLinkSettingsRequest {
  final DeepLinkSettingsSection section;
  final InstallerMode? installerMode;
  final bool? enableBackgroundUpdates;
  final BgGuardMode? bgGuardOnWiFi;
  final BgGuardMode? bgGuardWhileCharging;
  final int? updateInterval;
  final bool? checkOnStart;
  final bool? parallelDownloads;

  const DeepLinkSettingsRequest({
    required this.section,
    this.installerMode,
    this.enableBackgroundUpdates,
    this.bgGuardOnWiFi,
    this.bgGuardWhileCharging,
    this.updateInterval,
    this.checkOnStart,
    this.parallelDownloads,
  });
}

class DeepLinkSummaryLine {
  final String labelKey;
  final String? valueKey;
  final String? valueText;
  final int? pluralMinutes;

  const DeepLinkSummaryLine({
    required this.labelKey,
    this.valueKey,
    this.valueText,
    this.pluralMinutes,
  });
}

bool deepLinkIsUpdateAll(Uri uri) {
  final path = uri.path.toLowerCase();
  return path == '/all' || path == '/update';
}

bool deepLinkAutoInstall(Uri uri) {
  final autoInstall = uri.queryParameters['autoInstall'];
  return autoInstall == 'true' ||
      (deepLinkIsUpdateAll(uri) && autoInstall != 'false');
}

DeepLinkChange? deepLinkChange(Uri uri) {
  if (uri.host == 'settings') {
    return DeepLinkChange.settings;
  }
  if (uri.host == 'update' && deepLinkAutoInstall(uri)) {
    return DeepLinkChange.install;
  }
  return null;
}

bool deepLinkShouldExit(Uri uri, {required bool confirmed}) {
  if (!confirmed) return false;
  final headlessParam = uri.queryParameters['headless'];
  final exitParam = uri.queryParameters['exit'];
  final defaultHeadless = uri.host == 'update' && deepLinkIsUpdateAll(uri);
  return headlessParam == 'true' ||
      exitParam == 'true' ||
      (defaultHeadless && headlessParam != 'false' && exitParam != 'false');
}

bool? parseDeepLinkBool(String? value, String paramName) {
  if (value == null) return null;
  if (value == 'true') return true;
  if (value == 'false') return false;
  throw DeepLinkParseException(
    DeepLinkParseErrorKind.invalidInput,
    'Invalid $paramName value: $value',
  );
}

int? parseDeepLinkUpdateInterval(String? value) {
  if (value == null) return null;
  final parsed = int.tryParse(value);
  if (parsed == null ||
      (parsed != 0 &&
          (parsed < minDeepLinkUpdateIntervalMinutes ||
              parsed > maxDeepLinkUpdateIntervalMinutes))) {
    throw DeepLinkParseException(
      DeepLinkParseErrorKind.invalidInput,
      'Invalid interval value: $value',
    );
  }
  return parsed;
}

BgGuardMode? parseDeepLinkBgGuardMode(String? value, String paramName) {
  if (value == null) return null;
  for (final mode in BgGuardMode.values) {
    if (mode.name == value) return mode;
  }
  throw DeepLinkParseException(
    DeepLinkParseErrorKind.invalidInput,
    'Invalid $paramName value: $value',
  );
}

BgGuardMode? parseDeepLinkLegacyBgGuardBool(String? value, String paramName) {
  final parsed = parseDeepLinkBool(value, paramName);
  if (parsed == null) return null;
  return parsed ? BgGuardMode.checksOnly : BgGuardMode.checksAndUpdates;
}

void _validateExitParams(Uri uri) {
  parseDeepLinkBool(uri.queryParameters['headless'], 'headless');
  parseDeepLinkBool(uri.queryParameters['exit'], 'exit');
}

DeepLinkUpdateRequest parseDeepLinkUpdate(Uri uri) {
  final path = uri.path.toLowerCase();
  final isAll = deepLinkIsUpdateAll(uri);
  if (path.isNotEmpty && path != '/' && !isAll) {
    throw DeepLinkParseException(
      DeepLinkParseErrorKind.unknown,
      'Unknown update path: ${uri.path}',
    );
  }
  _validateExitParams(uri);
  final forceAll =
      parseDeepLinkBool(uri.queryParameters['forceAll'], 'forceAll') ?? true;
  final autoInstall =
      parseDeepLinkBool(uri.queryParameters['autoInstall'], 'autoInstall') ??
      isAll;
  final silentOnly =
      (parseDeepLinkBool(uri.queryParameters['silentOnly'], 'silentOnly') ??
          false) ||
      (parseDeepLinkBool(uri.queryParameters['silent'], 'silent') ?? false);
  final specificIds =
      uri.queryParameters['appId']
          ?.split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList() ??
      const <String>[];
  return DeepLinkUpdateRequest(
    isAll: isAll,
    forceAll: forceAll,
    autoInstall: autoInstall,
    silentOnly: silentOnly,
    specificIds: specificIds,
  );
}

List<String> resolveDeepLinkInstallIds({
  required List<String> pendingInstalledIds,
  List<String>? specificIds,
}) {
  if (specificIds == null || specificIds.isEmpty) {
    return List<String>.from(pendingInstalledIds);
  }
  final requested = specificIds.toSet();
  return pendingInstalledIds.where(requested.contains).toList();
}

DeepLinkSettingsRequest parseDeepLinkSettings(Uri uri) {
  final path = uri.path.toLowerCase();
  final segments = path.split('/').where((s) => s.isNotEmpty).toList();
  if (segments.isEmpty) {
    throw const DeepLinkParseException(
      DeepLinkParseErrorKind.unknown,
      'Missing settings section',
    );
  }
  final setting = segments[0];
  _validateExitParams(uri);

  if (setting == 'installer' || setting == 'installmethod') {
    final modeParam = uri.queryParameters['mode'];
    InstallerMode? mode;
    if (modeParam != null) {
      for (final candidate in InstallerMode.values) {
        if (candidate.name == modeParam) {
          mode = candidate;
          break;
        }
      }
    }
    if (mode == null) {
      throw DeepLinkParseException(
        DeepLinkParseErrorKind.invalidInput,
        'Invalid mode value: $modeParam',
      );
    }
    return DeepLinkSettingsRequest(
      section: DeepLinkSettingsSection.installer,
      installerMode: mode,
    );
  }

  if (setting == 'background') {
    final enabled = parseDeepLinkBool(
      uri.queryParameters['enabled'],
      'enabled',
    );
    final wifiGuard = parseDeepLinkBgGuardMode(
      uri.queryParameters['bgGuardOnWiFi'],
      'bgGuardOnWiFi',
    );
    final legacyWifi = parseDeepLinkLegacyBgGuardBool(
      uri.queryParameters['wifiOnly'],
      'wifiOnly',
    );
    final chargingGuard = parseDeepLinkBgGuardMode(
      uri.queryParameters['bgGuardWhileCharging'],
      'bgGuardWhileCharging',
    );
    final legacyCharging = parseDeepLinkLegacyBgGuardBool(
      uri.queryParameters['chargingOnly'],
      'chargingOnly',
    );
    final resolvedWifi = wifiGuard ?? legacyWifi;
    final resolvedCharging = chargingGuard ?? legacyCharging;
    if (enabled == null && resolvedWifi == null && resolvedCharging == null) {
      throw const DeepLinkParseException(
        DeepLinkParseErrorKind.invalidInput,
        'No recognized background settings parameters',
      );
    }
    return DeepLinkSettingsRequest(
      section: DeepLinkSettingsSection.background,
      enableBackgroundUpdates: enabled,
      bgGuardOnWiFi: resolvedWifi,
      bgGuardWhileCharging: resolvedCharging,
    );
  }

  if (setting == 'updates') {
    final interval = parseDeepLinkUpdateInterval(
      uri.queryParameters['interval'],
    );
    final checkOnStart = parseDeepLinkBool(
      uri.queryParameters['checkOnStart'],
      'checkOnStart',
    );
    final parallel = parseDeepLinkBool(
      uri.queryParameters['parallel'],
      'parallel',
    );
    if (interval == null && checkOnStart == null && parallel == null) {
      throw const DeepLinkParseException(
        DeepLinkParseErrorKind.invalidInput,
        'No recognized update settings parameters',
      );
    }
    return DeepLinkSettingsRequest(
      section: DeepLinkSettingsSection.updates,
      updateInterval: interval,
      checkOnStart: checkOnStart,
      parallelDownloads: parallel,
    );
  }

  throw DeepLinkParseException(
    DeepLinkParseErrorKind.unknown,
    'Unknown settings section: $setting',
  );
}

String _installerModeKey(InstallerMode mode) => switch (mode) {
  InstallerMode.system => 'installMethodSystem',
  InstallerMode.shizuku => 'installMethodShizuku',
  InstallerMode.external => 'installMethodExternal',
  InstallerMode.root => 'installMethodRoot',
};

String _bgGuardModeKey(BgGuardMode mode) => switch (mode) {
  BgGuardMode.nothing => 'bgGuardNothing',
  BgGuardMode.checksOnly => 'bgGuardChecksOnly',
  BgGuardMode.checksAndUpdates => 'bgGuardChecksAndUpdates',
};

List<DeepLinkSummaryLine> buildDeepLinkSettingsSummary(
  Uri uri,
  DeepLinkSettingsRequest request,
) {
  final lines = <DeepLinkSummaryLine>[];
  if (request.installerMode != null) {
    lines.add(
      DeepLinkSummaryLine(
        labelKey: 'installMethod',
        valueKey: _installerModeKey(request.installerMode!),
      ),
    );
  }
  if (request.enableBackgroundUpdates != null) {
    lines.add(
      DeepLinkSummaryLine(
        labelKey: 'enableBackgroundUpdates',
        valueKey: request.enableBackgroundUpdates! ? 'yes' : 'no',
      ),
    );
  }
  if (request.bgGuardOnWiFi != null) {
    lines.add(
      DeepLinkSummaryLine(
        labelKey: 'whenNotOnWiFi',
        valueKey: _bgGuardModeKey(request.bgGuardOnWiFi!),
      ),
    );
  }
  if (request.bgGuardWhileCharging != null) {
    lines.add(
      DeepLinkSummaryLine(
        labelKey: 'whenNotCharging',
        valueKey: _bgGuardModeKey(request.bgGuardWhileCharging!),
      ),
    );
  }
  if (request.updateInterval != null) {
    final interval = request.updateInterval!;
    lines.add(
      DeepLinkSummaryLine(
        labelKey: 'bgUpdateCheckInterval',
        valueKey: interval == 0 ? 'neverManualOnly' : null,
        pluralMinutes: interval > 0 ? interval : null,
      ),
    );
  }
  if (request.checkOnStart != null) {
    lines.add(
      DeepLinkSummaryLine(
        labelKey: 'checkOnStart',
        valueKey: request.checkOnStart! ? 'yes' : 'no',
      ),
    );
  }
  if (request.parallelDownloads != null) {
    lines.add(
      DeepLinkSummaryLine(
        labelKey: 'parallelDownloads',
        valueKey: request.parallelDownloads! ? 'yes' : 'no',
      ),
    );
  }
  if (deepLinkShouldExit(uri, confirmed: true)) {
    lines.add(const DeepLinkSummaryLine(labelKey: 'confirmLinkActionExit'));
  }
  return lines;
}

List<DeepLinkSummaryLine> buildDeepLinkUpdateSummary(
  Uri uri,
  DeepLinkUpdateRequest request,
) {
  final lines = <DeepLinkSummaryLine>[];
  if (request.hasSpecificIds) {
    lines.add(
      DeepLinkSummaryLine(
        labelKey: 'appsString',
        valueText: request.specificIds.join(', '),
      ),
    );
  } else {
    lines.add(
      const DeepLinkSummaryLine(labelKey: 'confirmLinkActionUpdateAll'),
    );
  }
  if (request.silentOnly) {
    lines.add(
      const DeepLinkSummaryLine(labelKey: 'confirmLinkActionSilentOnly'),
    );
  }
  if (deepLinkShouldExit(uri, confirmed: true)) {
    lines.add(const DeepLinkSummaryLine(labelKey: 'confirmLinkActionExit'));
  }
  return lines;
}
