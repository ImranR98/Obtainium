import 'package:easy_localization/easy_localization.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/models/typed_settings.dart';
import 'package:obtainium/providers/settings_provider.dart';

enum VersionSource { source, releaseTitle, releaseDate, regex, apk, pseudo }

const String versionExtractionAdvancedSetting = '_versionExtractionAdvanced';
const String compareInstalledVersionSetting = '_compareInstalledVersion';
const String installedVersionMatchChoiceSetting =
    '_installedVersionMatchChoice';

const Set<String> versionUiOnlySettingKeys = {
  versionExtractionAdvancedSetting,
  compareInstalledVersionSetting,
  installedVersionMatchChoiceSetting,
};

class VersionCapabilities {
  final bool html;
  final bool directApk;
  final bool supportsReleaseTitle;
  final bool supportsReleaseDate;
  final bool matchingDisallowed;
  final bool nativeCodeMatching;
  final bool regexAvailable;
  final String standardSourceLabel;
  final String standardSourceSummaryLabel;

  const VersionCapabilities({
    this.html = false,
    this.directApk = false,
    this.supportsReleaseTitle = false,
    this.supportsReleaseDate = false,
    this.matchingDisallowed = false,
    this.nativeCodeMatching = false,
    this.regexAvailable = true,
    this.standardSourceLabel = '',
    this.standardSourceSummaryLabel = '',
  });

  bool get isHtmlLike => html || directApk;
  bool get hasApkFallback => html || directApk;

  List<VersionSource> get availableSources {
    if (directApk) {
      return const [VersionSource.apk, VersionSource.pseudo];
    }
    if (html) {
      return [
        VersionSource.apk,
        VersionSource.regex,
        VersionSource.pseudo,
        if (supportsReleaseDate) VersionSource.releaseDate,
      ];
    }
    return [
      VersionSource.source,
      if (supportsReleaseTitle) VersionSource.releaseTitle,
      if (supportsReleaseDate) VersionSource.releaseDate,
    ];
  }

  VersionSource get defaultSource => availableSources.first;
}

String versionSourceLabelKey(VersionSource source) => switch (source) {
  VersionSource.source => 'versionFromSource',
  VersionSource.releaseTitle => 'versionFromReleaseTitle',
  VersionSource.releaseDate => 'versionFromReleaseDate',
  VersionSource.regex => 'versionFromRegex',
  VersionSource.apk => 'versionFromApk',
  VersionSource.pseudo => 'versionFromPseudo',
};

String versionSourceOptionLabel(
  VersionCapabilities capabilities,
  VersionSource source,
) {
  if (source == VersionSource.source &&
      capabilities.standardSourceLabel.isNotEmpty) {
    return tr(
      'versionFromSourceName',
      args: [capabilities.standardSourceLabel],
    );
  }
  return tr(versionSourceLabelKey(source));
}

bool _asBool(dynamic value) => value == true || value == 'true';

VersionSource resolveVersionSource(
  VersionCapabilities capabilities,
  Map<String, dynamic> settings,
) {
  final raw = settings[versionSourceSetting];
  if (raw is String && raw.isNotEmpty) {
    for (final source in capabilities.availableSources) {
      if (source.name == raw) return source;
    }
  }
  if (capabilities.isHtmlLike) {
    if (capabilities.supportsReleaseDate &&
        _asBool(settings['releaseDateAsVersion'])) {
      return VersionSource.releaseDate;
    }
    final regex = (settings['versionExtractionRegEx'] as String?)?.trim() ?? '';
    if (capabilities.html && regex.isNotEmpty) {
      return VersionSource.regex;
    }
    final notices = autoDisabledSettingNotices(settings);
    if (!apkVersionExtractionEnabled(TypedSettings(settings)) &&
        !notices.containsKey(extractVersionFromApkSetting)) {
      return VersionSource.pseudo;
    }
    return VersionSource.apk;
  }
  if (capabilities.supportsReleaseDate &&
      _asBool(settings['releaseDateAsVersion'])) {
    return VersionSource.releaseDate;
  }
  if (capabilities.supportsReleaseTitle &&
      _asBool(settings['releaseTitleAsVersion'])) {
    return VersionSource.releaseTitle;
  }
  return VersionSource.source;
}

void syncVersionSourceSettings(
  Map<String, dynamic> settings,
  VersionSource source,
  VersionCapabilities capabilities,
) {
  settings[versionSourceSetting] = source.name;
  settings['releaseDateAsVersion'] = source == VersionSource.releaseDate;
  if (capabilities.supportsReleaseTitle ||
      settings.containsKey('releaseTitleAsVersion')) {
    settings['releaseTitleAsVersion'] = source == VersionSource.releaseTitle;
  }
  if (capabilities.isHtmlLike) {
    settings[extractVersionFromApkSetting] = source != VersionSource.pseudo;
  }
}

class VersionPlan {
  final VersionSource source;
  final InstalledVersionMatch matchChoice;
  final bool matchingAvailable;
  final bool matchingEnabled;
  final bool canChooseVersionCode;
  final bool hasGlobalVersionRegex;

  const VersionPlan({
    required this.source,
    required this.matchChoice,
    required this.matchingAvailable,
    required this.matchingEnabled,
    required this.canChooseVersionCode,
    required this.hasGlobalVersionRegex,
  });
}

VersionPlan resolveVersionPlan(
  VersionCapabilities capabilities,
  Map<String, dynamic> settings,
) {
  final source = resolveVersionSource(capabilities, settings);
  final InstalledVersionMatch match;
  if (settings.containsKey(compareInstalledVersionSetting)) {
    final compareOn = _asBool(settings[compareInstalledVersionSetting]);
    final choice =
        settings[installedVersionMatchChoiceSetting]?.toString() ?? 'name';
    match = !compareOn
        ? InstalledVersionMatch.off
        : choice == 'code'
        ? InstalledVersionMatch.code
        : InstalledVersionMatch.name;
  } else {
    match = installedVersionMatchOf(TypedSettings(settings));
  }
  final trackOnly = _asBool(settings['trackOnly']);
  final matchingAvailable =
      !capabilities.matchingDisallowed &&
      source != VersionSource.releaseDate &&
      source != VersionSource.pseudo &&
      !trackOnly;
  final matchingEnabled =
      matchingAvailable && match != InstalledVersionMatch.off;
  final regex = (settings['versionExtractionRegEx'] as String?)?.trim() ?? '';
  final globalRegex =
      SettingsProvider.activeGlobalVersionExtractionRegEx?.trim() ?? '';
  final hasGlobalVersionRegex =
      !capabilities.isHtmlLike && globalRegex.isNotEmpty;
  var canChooseVersionCode = false;
  if (matchingAvailable) {
    if (capabilities.nativeCodeMatching) {
      canChooseVersionCode = true;
    } else if (capabilities.html) {
      canChooseVersionCode =
          source == VersionSource.apk ||
          (source == VersionSource.regex && regex.isNotEmpty);
    } else {
      canChooseVersionCode = regex.isNotEmpty;
    }
    if (match == InstalledVersionMatch.code) {
      canChooseVersionCode = true;
    }
  }
  return VersionPlan(
    source: source,
    matchChoice: match,
    matchingAvailable: matchingAvailable,
    matchingEnabled: matchingEnabled,
    canChooseVersionCode: canChooseVersionCode,
    hasGlobalVersionRegex: hasGlobalVersionRegex,
  );
}

String pseudoVersionMethodLabel(Map<String, dynamic> settings) {
  final method = settings['defaultPseudoVersioningMethod']?.toString();
  return switch (method) {
    'APKLinkHash' => tr('APKLinkHash'),
    'ETag' => 'ETag',
    _ => tr('partialAPKHash'),
  };
}

String _modeRegexSuffix(
  VersionCapabilities capabilities,
  Map<String, dynamic> settings,
) {
  final regex = (settings['versionExtractionRegEx'] as String?)?.trim() ?? '';
  if (regex.isNotEmpty) return tr('versionSummaryRegexApplied');
  if (!capabilities.isHtmlLike &&
      (SettingsProvider.activeGlobalVersionExtractionRegEx?.trim() ?? '')
          .isNotEmpty) {
    return tr('versionSummaryGlobalRegexApplied');
  }
  return '';
}

String versionSourceSummaryText(
  VersionCapabilities capabilities,
  Map<String, dynamic> settings,
) {
  final plan = resolveVersionPlan(capabilities, settings);
  switch (plan.source) {
    case VersionSource.source:
      final label = capabilities.standardSourceSummaryLabel.isNotEmpty
          ? capabilities.standardSourceSummaryLabel
          : capabilities.standardSourceLabel;
      final base = label.isEmpty
          ? tr('versionSummaryFromSource')
          : tr('versionSummaryFromSourceName', args: [label]);
      return base + _modeRegexSuffix(capabilities, settings);
    case VersionSource.releaseTitle:
      return tr('versionSummaryFromReleaseTitle') +
          _modeRegexSuffix(capabilities, settings);
    case VersionSource.releaseDate:
      final needsRegex =
          capabilities.html &&
          (settings['releaseDateRegEx']?.toString().trim() ?? '').isEmpty;
      return tr('versionSummaryFromReleaseDate') +
          (needsRegex ? tr('versionSummaryReleaseDateNeedsRegex') : '');
    case VersionSource.regex:
      return _asBool(settings['versionExtractWholePage'])
          ? tr('versionSummaryFromWholePageRegex')
          : tr('versionSummaryFromLinkRegex');
    case VersionSource.apk:
      return tr(
        'versionSummaryFromApkFallback',
        args: [pseudoVersionMethodLabel(settings)],
      );
    case VersionSource.pseudo:
      return tr(
        'versionSummaryPseudoOnly',
        args: [pseudoVersionMethodLabel(settings)],
      );
  }
}

String versionReconcileSummaryText(
  VersionCapabilities capabilities,
  Map<String, dynamic> settings,
) {
  final plan = resolveVersionPlan(capabilities, settings);
  if (!plan.matchingAvailable) {
    if (capabilities.matchingDisallowed) {
      return '';
    }
    if (plan.source == VersionSource.releaseDate) {
      return tr('versionReconcileSummaryReleaseDate');
    }
    if (plan.source == VersionSource.pseudo) {
      return tr('versionReconcileSummaryPseudo');
    }
    if (_asBool(settings['trackOnly'])) {
      return tr('versionReconcileSummaryTrackOnly');
    }
    return '';
  }
  if (!plan.matchingEnabled) {
    return tr('versionReconcileSummaryOff');
  }
  if (plan.matchChoice == InstalledVersionMatch.code) {
    return tr('versionReconcileSummaryCode');
  }
  return tr('versionReconcileSummaryName');
}

void applyVersionUiValues(
  Map<String, dynamic> values,
  VersionCapabilities capabilities,
) {
  final source = resolveVersionSource(capabilities, values);
  syncVersionSourceSettings(values, source, capabilities);
  if (capabilities.matchingDisallowed) {
    setInstalledVersionMatch(values, InstalledVersionMatch.off);
  } else {
    final toggle = values[compareInstalledVersionSetting];
    final compareOn = toggle == null
        ? installedVersionMatchOf(TypedSettings(values)) !=
              InstalledVersionMatch.off
        : _asBool(toggle);
    final choice =
        values[installedVersionMatchChoiceSetting]?.toString() ?? 'name';
    final match = !compareOn
        ? InstalledVersionMatch.off
        : choice == 'code'
        ? InstalledVersionMatch.code
        : InstalledVersionMatch.name;
    setInstalledVersionMatch(values, match);
  }
  for (final key in versionUiOnlySettingKeys) {
    values.remove(key);
  }
}

void seedVersionUiValues(
  Map<String, dynamic> values,
  VersionCapabilities capabilities,
) {
  final match = installedVersionMatchOf(TypedSettings(values));
  values[compareInstalledVersionSetting] = match != InstalledVersionMatch.off;
  values[installedVersionMatchChoiceSetting] =
      match == InstalledVersionMatch.code ? 'code' : 'name';
  values[versionSourceSetting] = resolveVersionSource(
    capabilities,
    values,
  ).name;
}
