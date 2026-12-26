import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/app_sources/github.dart';
import 'package:obtainium/components/github_actions_picker.dart';
import 'package:obtainium/components/auto_disabled_setting_notice.dart';
import 'package:obtainium/components/generated_form_renderer.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/models/version_plan.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:obtainium/utils/nav_helper.dart';
import 'package:provider/provider.dart';

/// Opens the additional-options page for an app, optionally scrolled to the
/// section with the given [GeneratedFormHeader.id], and applies the changes.
Future<void> showAppAdditionalOptions(
  BuildContext context,
  String appId, {
  String? scrollToSection,
}) async {
  final appsProvider = context.read<AppsProvider>();
  final app = appsProvider.apps[appId];
  if (app == null) return;
  AppSource? source;
  try {
    source = SourceProvider().getSource(
      app.app.url,
      overrideSource: app.app.overrideSource,
    );
  } catch (_) {
    source = null;
  }
  final values = await showAdditionalOptionsPage(
    context,
    source,
    app,
    scrollToSection: scrollToSection,
  );
  if (values == null || !context.mounted) return;
  await applyAdditionalOptionChanges(context, source, app, values);
}

Future<Map<String, dynamic>?> showAdditionalOptionsPage(
  BuildContext context,
  AppSource? source,
  AppInMemory? app, {
  String? scrollToSection,
}) {
  final initialValues = <String, dynamic>{};
  if (app != null) {
    initialValues.addAll(app.app.additionalSettings);
    if (source != null) {
      seedVersionUiValues(initialValues, source.versionCapabilities);
    }
  }
  final items =
      <List<GeneratedFormItem>>[
        ...(source?.combinedAppSpecificSettingFormItems ?? []),
      ].map((row) {
        row = row.map((e) {
          if (initialValues[e.key] != null) {
            e.value = initialValues[e.key];
          }
          return e;
        }).toList();
        return row;
      }).toList();

  Map<String, dynamic> values = {};
  return Navigator.of(context).push<Map<String, dynamic>>(
    MaterialPageRoute(
      traversalEdgeBehavior: traversalEdgeBehaviorFor(context),
      builder: (ctx) => PopScope<Map<String, dynamic>>(
        // Leaving the page saves the settings, so there is no Continue button.
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          // While a text field is being edited, the first BACK only dismisses
          // the keyboard; it must not also save and leave.
          if (isEditingTextField()) {
            FocusManager.instance.primaryFocus?.unfocus();
            return;
          }
          Navigator.of(ctx).pop(values);
        },
        child: _AdditionalOptionsPage(
          title: tr('additionalOptions'),
          source: source,
          items: items,
          app: app,
          scrollToSection: scrollToSection,
          onValuesChanged: (v) => values = v,
        ),
      ),
    ),
  );
}

App? githubModeSwitchPlaceholder(
  AppSource? source,
  AppInMemory current,
  Map<String, dynamic> settings,
) {
  if (source is! GitHub) return null;
  final enteringActions = GitHub.actionsEnabledFor(source, settings);
  if (GitHub.actionsEnabledFor(source, current.app.additionalSettings) ==
      enteringActions) {
    return null;
  }
  final nextSettings = Map<String, dynamic>.from(settings)
    ..remove(latestVersionIsPseudoSetting)
    ..remove(GitHub.installedRunSetting);
  var installed = current.app.installedVersion;
  final updated = current.installedInfo?.lastUpdateTime;
  if (enteringActions) {
    final run = current.app.additionalSettings[GitHub.installedRunSetting];
    nextSettings.remove(GitHub.awaitingReleaseSetting);
    if (installed != null && run is Map && run['version'] is String) {
      if (updated != null && updated > 0 && run['updated'] == updated &&
          run['selection'] == GitHub.actionsSelection(current.app, settings)) {
        installed = run['version'] as String;
      } else if (installed == run['version']) {
        installed = realInstalledVersionOf(current.app, current.installedInfo);
      }
    }
  } else {
    nextSettings[GitHub.awaitingReleaseSetting] = true;
    if (installed != null && updated != null && updated > 0 &&
        !current.app.settings.getBool('trackOnly')) {
      nextSettings[GitHub.installedRunSetting] = {
        'version': installed,
        'updated': updated,
        'selection': GitHub.actionsSelection(
          current.app, current.app.additionalSettings,
        ),
      };
    }
  }
  return current.app.copyWith(
    additionalSettings: nextSettings,
    installedVersion: installed,
    latestVersion: installed ?? tr('unknown'),
    apkUrls: [MapEntry(tr('unknown'), 'placeholder')],
    otherAssetUrls: const [],
    preferredApkIndex: 0,
    apkSizeBytes: null,
    releaseDate: null,
    releaseUrl: null,
    changeLog: null,
    lastUpdateCheck: null,
    latestVersionChangedAt: null,
    skippedVersion: null,
    newerReleasesFilteredOut: null,
    consecutiveFailedChecks: 0,
    updateHealthDismissedVersion: null,
  );
}

Future<void> applyAdditionalOptionChanges(
  BuildContext context,
  AppSource? source,
  AppInMemory app,
  Map<String, dynamic> values, {
  ValueChanged<bool>? onBusyChanged,
}) async {
  final appsProvider = context.read<AppsProvider>();
  final Map<String, dynamic> originalSettings = app.app.additionalSettings;
  final savedValues = Map<String, dynamic>.from(values);
  // The additional-options form does not include every stored setting
  // (e.g. the add-time package ID field and source-config overrides such as
  // credentials), so carry those over instead of dropping them.
  originalSettings.forEach((key, value) {
    savedValues.putIfAbsent(key, () => value);
  });
  final capabilities = source?.versionCapabilities;
  final previousMode = capabilities == null
      ? null
      : resolveVersionSource(capabilities, originalSettings);
  final previousMatch = installedVersionMatchOf(
    TypedSettings(originalSettings),
  );
  if (capabilities != null) {
    applyVersionUiValues(savedValues, capabilities);
  }
  GitHub.normalizeActionsVersion(source, savedValues);
  final currentMatch = installedVersionMatchOf(TypedSettings(savedValues));
  final currentMode = capabilities == null
      ? null
      : resolveVersionSource(capabilities, savedValues);
  final versionMatchingJustEnabled =
      previousMatch == InstalledVersionMatch.off &&
      currentMatch != InstalledVersionMatch.off;
  if (currentMode == VersionSource.releaseDate ||
      currentMode == VersionSource.pseudo) {
    removeAutoDisabledSettingNotice(savedValues, extractVersionFromApkSetting);
    removeAutoDisabledSettingNotice(savedValues, versionDetectionSetting);
  } else {
    if (currentMode != null && currentMode != VersionSource.apk) {
      removeAutoDisabledSettingNotice(
        savedValues,
        extractVersionFromApkSetting,
      );
    }
    if (currentMatch != InstalledVersionMatch.off) {
      removeAutoDisabledSettingNotice(savedValues, versionDetectionSetting);
    }
  }
  setInstalledVersionMatch(savedValues, currentMatch);
  if (originalSettings.containsKey(GitHub.installedRunSetting) &&
      GitHub.actionsEnabledFor(source, savedValues)) {
    app.installedInfo = await getInstalledInfo(app.app.id);
    if (!context.mounted) return;
  }
  final placeholder = githubModeSwitchPlaceholder(source, app, savedValues);
  final releaseSettingsOnly =
      placeholder == null && !GitHub.actionsEnabledFor(source, savedValues);
  app.app = placeholder ?? app.app.copyWith(additionalSettings: savedValues);
  if (source?.enforceTrackOnly == true) {
    app.app = app.app.copyWith(
      additionalSettings: Map<String, dynamic>.from(app.app.additionalSettings)
        ..['trackOnly'] = true,
    );
    if (context.mounted) {
      showMessage(tr('appsFromSourceAreTrackOnly'), context);
    }
  }
  final newReleaseDateMode = currentMode == VersionSource.releaseDate;
  final oldReleaseDateMode = previousMode == VersionSource.releaseDate;
  final releaseDateVersionEnabled = newReleaseDateMode && !oldReleaseDateMode;
  final releaseDateVersionDisabled = !newReleaseDateMode && oldReleaseDateMode;
  if (releaseSettingsOnly && releaseDateVersionEnabled) {
    if (app.app.releaseDate != null) {
      final bool isUpdated = app.app.installedVersion == app.app.latestVersion;
      app.app = app.app.copyWith(
        latestVersion: app.app.releaseDate!.microsecondsSinceEpoch.toString(),
      );
      if (isUpdated) {
        app.app = app.app.copyWith(installedVersion: app.app.latestVersion);
      }
    }
  } else if (releaseSettingsOnly && releaseDateVersionDisabled) {
    app.app = app.app.copyWith(
      installedVersion:
          app.installedInfo?.versionName ?? app.app.installedVersion,
    );
  }
  await appsProvider.saveApps(
    [app.app],
    attemptToCorrectInstallStatus: placeholder == null,
  );
  if (!context.mounted) return;
  await refreshAppMetadata(
    context,
    appId: app.app.id,
    resetVersion: releaseSettingsOnly && versionMatchingJustEnabled,
    onBusyChanged: onBusyChanged,
  );
}

/// Re-fetches an app's metadata, optionally resetting its installed version to
/// the latest version, and reports transient busy state through
/// [onBusyChanged].
Future<void> refreshAppMetadata(
  BuildContext context, {
  required String appId,
  bool resetVersion = false,
  bool allowDisabled = false,
  ValueChanged<bool>? onBusyChanged,
}) async {
  final appsProvider = context.read<AppsProvider>();
  onBusyChanged?.call(true);
  try {
    await appsProvider.checkUpdate(appId, allowDisabled: allowDisabled);
    if (resetVersion) {
      final currentAim = appsProvider.apps[appId];
      if (currentAim != null &&
          !autoDisabledSettingNotices(
            currentAim.app.additionalSettings,
          ).containsKey(versionDetectionSetting)) {
        if (currentAim.app.installedVersion != null) {
          final updatedApp = currentAim.app.copyWith(
            installedVersion: currentAim.app.latestVersion,
          );
          await appsProvider.saveApps([updatedApp]);
        }
      }
    }
  } catch (err) {
    if (err is RepositoryRenamedError && context.mounted) {
      await appsProvider.updatePendingRepoRename(appId, err.newUrl);
    } else if (context.mounted) {
      showError(err, context);
    }
  } finally {
    onBusyChanged?.call(false);
  }
}

class _AdditionalOptionsPage extends StatefulWidget {
  const _AdditionalOptionsPage({
    required this.title,
    required this.items,
    required this.app,
    required this.source,
    required this.onValuesChanged,
    this.scrollToSection,
  });

  final String title;
  final List<List<GeneratedFormItem>> items;
  final AppInMemory? app;
  final AppSource? source;
  final ValueChanged<Map<String, dynamic>> onValuesChanged;
  final String? scrollToSection;

  @override
  State<_AdditionalOptionsPage> createState() => _AdditionalOptionsPageState();
}

class _AdditionalOptionsPageState extends State<_AdditionalOptionsPage> {
  final Map<String, dynamic> _formValues = {};
  int _formGeneration = 0;

  @override
  void initState() {
    super.initState();
    final source = widget.source;
    if (source is GitHub && !source.hostChanged) {
      _formValues.addAll(widget.app?.app.additionalSettings ?? const {});
    }
    for (final row in widget.items) {
      for (final item in row) {
        if (item is! GeneratedFormHeader) {
          _formValues[item.key] = item.value;
        }
      }
    }
    final target = widget.scrollToSection;
    if (target != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollTo(target));
    }
  }

  void _handleNoticeAction(String setting, bool enable) {
    final aim = widget.app;
    if (aim == null) return;
    final updatedSettings = Map<String, dynamic>.from(
      aim.app.additionalSettings,
    );
    removeAutoDisabledSettingNotice(updatedSettings, setting);
    if (setting == extractVersionFromApkSetting) {
      if (!enable) {
        removeAutoDisabledSettingNotice(
          updatedSettings,
          versionDetectionSetting,
        );
      }
      _formValues[versionSourceSetting] = enable
          ? VersionSource.apk.name
          : VersionSource.pseudo.name;
      _formGeneration++;
    }
    setState(() {
      aim.app = aim.app.copyWith(additionalSettings: updatedSettings);
      if (widget.source is GitHub) {
        _formValues.remove(autoDisabledSettingNoticesSetting);
        if (updatedSettings.containsKey(autoDisabledSettingNoticesSetting)) {
          _formValues[autoDisabledSettingNoticesSetting] =
              updatedSettings[autoDisabledSettingNoticesSetting];
        }
        widget.onValuesChanged(_formValues);
      }
    });
  }

  Future<void> _scrollTo(String sectionId) async {
    BuildContext? targetContext;
    for (var attempt = 0; attempt < 4; attempt++) {
      targetContext = GlobalObjectKey(sectionId).currentContext;
      if (targetContext != null) break;
      await Future.delayed(const Duration(milliseconds: 150));
      if (!mounted) return;
    }
    if (targetContext == null || !targetContext.mounted) return;
    await Scrollable.ensureVisible(
      targetContext,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    final app = widget.app?.app;
    final actionsMode = GitHub.actionsEnabledFor(source, _formValues);
    final items = GitHub.visibleActionsFormItems(
      widget.items,
      source,
      _formValues,
    );
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      body: CustomScrollView(
        slivers: [
          CustomAppBar(title: widget.title),
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                0,
                16,
                MediaQuery.of(context).padding.bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (actionsMode && source is GitHub && app != null)
                    GitHubActionsPickerButton(
                      source: source,
                      url: app.url,
                      settings: _formValues,
                      onSelected: (selection) {
                        setState(() {
                          _formValues.addAll(selection);
                          _formGeneration++;
                        });
                        widget.onValuesChanged(_formValues);
                      },
                    ),
                  if (!actionsMode && app != null)
                    AutoDisabledSettingNotice(
                      app: app,
                      onTurnOn: (setting) => _handleNoticeAction(setting, true),
                      onKeepOff: (setting) =>
                          _handleNoticeAction(setting, false),
                    ),
                  TvInitialFocus(
                    child: GeneratedForm(
                      key: ValueKey('additional-options-$_formGeneration'),
                      tileMode: true,
                      items: _formGeneration == 0
                          ? items
                          : cloneFormItems(items)
                                .map(
                                  (row) => row.map((item) {
                                    if (item is! GeneratedFormHeader &&
                                        _formValues.containsKey(item.key)) {
                                      item.value = _formValues[item.key];
                                    }
                                    return item;
                                  }).toList(),
                                )
                                .toList(),
                      onValueChanges: (v, valid, isBuilding) {
                        final merged = GitHub.mergeActionsFormValues(
                          source,
                          _formValues,
                          v,
                        );
                        _formValues
                          ..clear()
                          ..addAll(merged);
                        widget.onValuesChanged(merged);
                        if (actionsMode !=
                            GitHub.actionsEnabledFor(source, merged)) {
                          setState(() => _formGeneration++);
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
