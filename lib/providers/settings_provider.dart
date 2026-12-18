// Exposes functions used to save/load app settings

import 'dart:async';
import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/main.dart';

import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/providers/document_tree_bridge.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:obtainium/services/dcl_support.dart';
import 'package:obtainium/services/socks_proxy.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_storage/shared_storage.dart' as saf;

const String obtainiumTempId = 'imranr98_obtainium_github.com';
const String obtainiumId = 'dev.imranr.obtainium';
const String obtainiumUrl = 'https://github.com/ImranR98/Obtainium';

/// Sentinel stored as the export directory on devices without a document-tree
/// picker (typically TVs): exports go to `Downloads/Obtainium/` through
/// MediaStore instead of a user-picked SAF tree.
const String kDownloadsExportDir = 'tv-downloads:';
const Color obtainiumThemeColor = Color(0xFF6438B5);

Locale? tryParseLocale(String? localeString) {
  if (localeString == null) return null;
  final split = localeString.split('-');
  if (split.length == 3) {
    return Locale.fromSubtags(
      languageCode: split[0],
      scriptCode: split[1],
      countryCode: split[2],
    );
  }
  if (split.length == 2) {
    return Locale(split[0], split[1]);
  }
  if (split.isNotEmpty) {
    return Locale(split[0]);
  }
  return null;
}

enum InstallerMode { system, shizuku, external, root }

enum GroupByMode { none, category, source }

enum ThemeSettings { system, light, dark }

enum SortColumnSettings { added, nameAuthor, authorName, releaseDate }

enum SortOrderSettings { ascending, descending }

enum ColourSchemeMode { standard, vibrant, expressive, materialYou, monochrome }

enum ActionBannerMode { all, updatesOnly, none }

enum VerificationShareMode { verifiedApps, anyApp, none }

enum AppFont { montserrat, detectedSystem, flutterDefault }

/// How much vertical space each app row uses in the app list.
enum AppListDensity { standard, compact, dense }

/// What background work may run when a guard condition (not on Wi-Fi, not
/// charging) is unmet. When the condition is met the mode is irrelevant.
enum BgGuardMode { nothing, checksOnly, checksAndUpdates }

class SettingsProvider with ChangeNotifier {
  static SettingsProvider? _active;

  static String? get activeGlobalVersionExtractionRegEx =>
      _active?.globalVersionExtractionRegEx;

  static String? get activeGlobalMatchGroupToUse =>
      _active?.globalMatchGroupToUse;

  SharedPreferences? prefs;
  String? defaultAppDir;
  bool justStarted = true;
  bool isTV = false;
  Future<void>? _initializeFuture;

  T? _get<T>(String key) {
    final value = prefs?.get(key);
    if (value is T) return value;
    return null;
  }

  bool? _getBool(String key) => _get<bool>(key);
  int? _getInt(String key) => _get<int>(key);
  double? _getDouble(String key) => _get<double>(key);
  String? _getString(String key) => _get<String>(key);

  final String sourceUrl = obtainiumUrl;

  /// Platform properties that are stable for the process lifetime but expensive
  /// to fetch (platform channel round-trips). Cached across all provider instances.
  static String? _cachedDefaultAppDir;
  static bool? _cachedIsTV;

  Future<void> initializeSettings() {
    return _initializeFuture ??= _initializeSettings();
  }

  Future<void> _initializeSettings() async {
    prefs = await SharedPreferences.getInstance();
    _active = this;
    HttpService.setDefaultCertificatePinning(
      _getBool('enableCertificatePinning') ?? false,
    );
    HttpService.setAndroidCertStoreEnabled(
      useAndroidCertStore && !memoryDclRestricted,
    );
    HttpService.setSocksProxy(socksProxy);
    _cachedDefaultAppDir ??= (await getAppStorageDir()).path;
    if (_cachedIsTV == null) {
      final info = await DeviceInfoPlugin().androidInfo;
      _cachedIsTV =
          info.systemFeatures.contains('android.hardware.type.television') ||
          info.systemFeatures.contains('android.software.leanback');
    }
    defaultAppDir = _cachedDefaultAppDir;
    isTV = _cachedIsTV!;
    _migrateLegacyExportSetting();
    _normalizeInstallPreference();
    _migrateGroupBySetting();
    _migrateAppFontSetting();
    notifyListeners();
  }

  void _migrateLegacyExportSetting() {
    if (_getInt('exportSettings') != null) return;
    final legacyBool = _getBool('exportSettings');
    if (legacyBool != null) {
      prefs?.setInt('exportSettings', legacyBool ? 1 : 0);
    }
  }

  void _migrateGroupBySetting() {
    if (_getString('groupBy') != null) return;
    final legacy = _getBool('groupByCategory');
    if (legacy != null) {
      prefs?.setString(
        'groupBy',
        legacy ? GroupByMode.category.name : GroupByMode.none.name,
      );
      unawaited(prefs?.remove('groupByCategory') ?? Future.value());
    }
  }

  void _normalizeInstallPreference() {
    if (_getString('installMethod') != null) return;
    final shizukuFlag = _getBool('useShizuku');
    if (shizukuFlag != null) {
      prefs?.setString(
        'installMethod',
        shizukuFlag ? InstallerMode.shizuku.name : InstallerMode.system.name,
      );
      unawaited(prefs?.remove('useShizuku') ?? Future.value());
    }
  }

  void _migrateAppFontSetting() {
    if (_getString('appFont') != null) return;
    final legacy = _getBool('useSystemFont');
    if (legacy != null) {
      prefs?.setString(
        'appFont',
        legacy ? AppFont.detectedSystem.name : AppFont.montserrat.name,
      );
      unawaited(prefs?.remove('useSystemFont') ?? Future.value());
    }
  }

  AppFont get appFont {
    final stored = _getString('appFont');
    if (stored != null && AppFont.values.any((f) => f.name == stored)) {
      return AppFont.values.byName(stored);
    }
    return _getBool('useSystemFont') == true
        ? AppFont.detectedSystem
        : AppFont.montserrat;
  }

  set appFont(AppFont font) {
    prefs?.setString('appFont', font.name);
    notifyListeners();
  }

  String get installerMode {
    final stored = _getString('installMethod');
    if (stored != null && InstallerMode.values.any((m) => m.name == stored)) {
      return stored;
    }
    return InstallerMode.system.name;
  }

  set installerMode(String mode) {
    final resolved = InstallerMode.values.any((m) => m.name == mode)
        ? mode
        : InstallerMode.system.name;
    prefs?.setString('installMethod', resolved);
    notifyListeners();
  }

  bool get useShizuku => installerMode == InstallerMode.shizuku.name;

  set useShizuku(bool useShizuku) {
    installerMode = useShizuku
        ? InstallerMode.shizuku.name
        : InstallerMode.system.name;
  }

  String get shizukuInstallerMode {
    final stored = _getString('shizukuInstallerMode');
    return stored == 'shizuku' || stored == 'dhizuku' ? stored! : 'auto';
  }

  set shizukuInstallerMode(String mode) {
    prefs?.setString(
      'shizukuInstallerMode',
      mode == 'shizuku' || mode == 'dhizuku' ? mode : 'auto',
    );
    notifyListeners();
  }

  String? get externalInstallerPackage =>
      getSettingString('externalInstallerPackage');

  set externalInstallerPackage(String? val) {
    if (val == null || val.isEmpty) {
      prefs?.remove('externalInstallerPackage');
    } else {
      prefs?.setString('externalInstallerPackage', val);
    }
    notifyListeners();
  }

  String? get externalInstallerComponent =>
      getSettingString('externalInstallerComponent');

  set externalInstallerComponent(String? val) {
    if (val == null || val.isEmpty) {
      prefs?.remove('externalInstallerComponent');
    } else {
      prefs?.setString('externalInstallerComponent', val);
    }
    notifyListeners();
  }

  ThemeSettings get theme {
    final stored = _getInt('theme');
    if (stored != null && stored >= 0 && stored < ThemeSettings.values.length) {
      return ThemeSettings.values[stored];
    }
    return ThemeSettings.system;
  }

  set theme(ThemeSettings t) {
    prefs?.setInt('theme', t.index);
    notifyListeners();
  }

  Color get themeColor {
    final int? colorCode = _getInt('themeColor');
    return (colorCode != null) ? Color(colorCode) : obtainiumThemeColor;
  }

  set themeColor(Color themeColor) {
    prefs?.setInt('themeColor', themeColor.toARGB32());
    notifyListeners();
  }

  ColourSchemeMode get colourSchemeMode {
    final stored = _getInt('colourSchemeMode');
    if (stored != null &&
        stored >= 0 &&
        stored < ColourSchemeMode.values.length) {
      return ColourSchemeMode.values[stored];
    }
    return (_getBool('useMaterialYou') ?? false)
        ? ColourSchemeMode.materialYou
        : ColourSchemeMode.standard;
  }

  set colourSchemeMode(ColourSchemeMode mode) {
    prefs?.setInt('colourSchemeMode', mode.index);
    prefs?.setBool('useMaterialYou', mode == ColourSchemeMode.materialYou);
    notifyListeners();
  }

  bool get useBlackTheme {
    return _getBool('useBlackTheme') ?? false;
  }

  set useBlackTheme(bool useBlackTheme) {
    prefs?.setBool('useBlackTheme', useBlackTheme);
    notifyListeners();
  }

  int get updateInterval {
    final stored = _getInt('updateInterval') ?? 360;
    return stored < 0 ? 0 : stored;
  }

  set updateInterval(int min) {
    prefs?.setInt('updateInterval', min);
    notifyListeners();
  }

  double get updateIntervalSliderVal {
    final stored = _getDouble('updateIntervalSliderVal') ?? 6.0;
    return stored < 0 ? 0.0 : stored;
  }

  set updateIntervalSliderVal(double val) {
    prefs?.setDouble('updateIntervalSliderVal', val);
    notifyListeners();
  }

  bool get checkOnStart {
    return _getBool('checkOnStart') ?? false;
  }

  set checkOnStart(bool checkOnStart) {
    prefs?.setBool('checkOnStart', checkOnStart);
    notifyListeners();
  }

  bool get useRefreshButton {
    return _getBool('useRefreshButton') ?? false;
  }

  set useRefreshButton(bool useRefreshButton) {
    prefs?.setBool('useRefreshButton', useRefreshButton);
    notifyListeners();
  }

  SortColumnSettings get sortColumn {
    final stored = _getInt('sortColumn');
    if (stored != null &&
        stored >= 0 &&
        stored < SortColumnSettings.values.length) {
      return SortColumnSettings.values[stored];
    }
    return SortColumnSettings.nameAuthor;
  }

  set sortColumn(SortColumnSettings s) {
    prefs?.setInt('sortColumn', s.index);
    notifyListeners();
  }

  SortOrderSettings get sortOrder {
    final stored = _getInt('sortOrder');
    if (stored != null &&
        stored >= 0 &&
        stored < SortOrderSettings.values.length) {
      return SortOrderSettings.values[stored];
    }
    return SortOrderSettings.ascending;
  }

  set sortOrder(SortOrderSettings s) {
    prefs?.setInt('sortOrder', s.index);
    notifyListeners();
  }

  bool checkAndFlipFirstRun() {
    final bool result = _getBool('firstRun') ?? true;
    if (result) {
      prefs?.setBool('firstRun', false);
    }
    return result;
  }

  bool get welcomeShown {
    return _getBool('welcomeShown') ?? false;
  }

  set welcomeShown(bool welcomeShown) {
    prefs?.setBool('welcomeShown', welcomeShown);
    notifyListeners();
  }

  bool get googleVerificationWarningShown {
    return _getBool('googleVerificationWarningShown') ?? false;
  }

  set googleVerificationWarningShown(bool googleVerificationWarningShown) {
    prefs?.setBool(
      'googleVerificationWarningShown',
      googleVerificationWarningShown,
    );
    notifyListeners();
  }

  bool checkJustStarted() {
    if (justStarted) {
      justStarted = false;
      return true;
    }
    return false;
  }

  /// Prompts the user for the Android install-permission grant. Loops until
  /// granted (if [enforce] is true) or cancelled. Has a maximum iteration limit
  /// to prevent infinite loops on systems where the permission dialog never
  /// appears.
  Future<bool> getInstallPermission({bool enforce = false}) async {
    var attempts = 0;
    const maxAttempts = 10;
    while (!(await Permission.requestInstallPackages.isGranted)) {
      unawaited(
        Fluttertoast.showToast(
          msg: tr('pleaseAllowInstallPerm'),
          toastLength: Toast.LENGTH_LONG,
        ),
      );
      if ((await Permission.requestInstallPackages.request()) ==
          PermissionStatus.granted) {
        return true;
      }
      if (!enforce || ++attempts >= maxAttempts) {
        return false;
      }
      await Future.delayed(const Duration(seconds: 1));
    }
    return true;
  }

  bool get showAppWebpage {
    return _getBool('showAppWebpage') ?? false;
  }

  set showAppWebpage(bool show) {
    prefs?.setBool('showAppWebpage', show);
    notifyListeners();
  }

  bool get pinUpdates {
    return _getBool('pinUpdates') ?? true;
  }

  set pinUpdates(bool value) {
    prefs?.setBool('pinUpdates', value);
    notifyListeners();
  }

  bool get buryNonInstalled {
    return _getBool('buryNonInstalled') ?? false;
  }

  set buryNonInstalled(bool value) {
    prefs?.setBool('buryNonInstalled', value);
    notifyListeners();
  }

  String get groupBy {
    final stored = _getString('groupBy');
    if (stored != null && GroupByMode.values.any((m) => m.name == stored)) {
      return stored;
    }
    return GroupByMode.none.name;
  }

  set groupBy(String mode) {
    final resolved = GroupByMode.values.any((m) => m.name == mode)
        ? mode
        : GroupByMode.none.name;
    prefs?.setString('groupBy', resolved);
    notifyListeners();
  }

  bool get hideTrackOnlyWarning {
    return _getBool('hideTrackOnlyWarning') ?? false;
  }

  set hideTrackOnlyWarning(bool show) {
    prefs?.setBool('hideTrackOnlyWarning', show);
    notifyListeners();
  }

  bool get hideAPKOriginWarning {
    return _getBool('hideAPKOriginWarning') ?? false;
  }

  set hideAPKOriginWarning(bool show) {
    prefs?.setBool('hideAPKOriginWarning', show);
    notifyListeners();
  }

  String? getSettingString(String settingId) {
    final String? str = _getString(settingId);
    return str?.isNotEmpty == true ? str : null;
  }

  void setSettingString(String settingId, String value) {
    prefs?.setString(settingId, value);
    notifyListeners();
  }

  bool getSettingBool(String settingId) {
    return _getBool(settingId) ?? false;
  }

  void setSettingBool(String settingId, bool value) {
    prefs?.setBool(settingId, value);
    notifyListeners();
  }

  String? _categoriesRaw;
  Map<String, int>? _categoriesCache;

  Map<String, int> get categories {
    final raw = _getString('categories') ?? '{}';
    if (raw != _categoriesRaw || _categoriesCache == null) {
      _categoriesRaw = raw;
      try {
        _categoriesCache = Map<String, int>.from(jsonDecode(raw));
      } catch (e) {
        AppLogger.error(e, message: 'Corrupted categories data, resetting');
        _categoriesCache = <String, int>{};
      }
    }
    return _categoriesCache!;
  }

  void setCategories(Map<String, int> cats, {AppsProvider? appsProvider}) {
    if (appsProvider != null) {
      final List<App> changedApps = appsProvider
          .getAppValues()
          .map((a) {
            if (!a.app.categories.any((c) => !cats.keys.contains(c))) {
              return null;
            }
            final app = a.app.copyWith(
              categories: List<String>.from(a.app.categories)
                ..removeWhere((c) => !cats.keys.contains(c)),
            );
            return app;
          })
          .where((element) => element != null)
          .map((e) => e as App)
          .toList();
      if (changedApps.isNotEmpty) {
        appsProvider.saveApps(changedApps).catchError((e) {
          AppLogger.error(
            e,
            message: 'Failed to save apps during category update',
          );
        });
      }
    }
    prefs?.setString('categories', jsonEncode(cats));
    // Deleted/renamed categories must not leave stale exclusions behind.
    final excluded = categoriesExcludedFromChecks
        .where(cats.containsKey)
        .toSet();
    prefs?.setString(
      'categoriesExcludedFromChecks',
      jsonEncode(excluded.toList()),
    );
    notifyListeners();
  }

  /// Categories whose apps are skipped by automatic update checks (#3375).
  Set<String> get categoriesExcludedFromChecks {
    final raw = _getString('categoriesExcludedFromChecks');
    if (raw == null || raw.isEmpty) return <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.map((e) => e.toString()).toSet();
      }
    } catch (e) {
      AppLogger.error(
        e,
        message: 'Corrupted category exclusion data, resetting',
      );
    }
    return <String>{};
  }

  set categoriesExcludedFromChecks(Set<String> categories) {
    prefs?.setString(
      'categoriesExcludedFromChecks',
      jsonEncode(categories.toList()),
    );
    notifyListeners();
  }

  Locale? get forcedLocale {
    final fl = tryParseLocale(_getString('forcedLocale'));
    final set =
        supportedLocales.where((element) => element.key == fl).isNotEmpty
        ? fl
        : null;
    return set;
  }

  set forcedLocale(Locale? fl) {
    if (fl == null) {
      prefs?.remove('forcedLocale');
    } else if (supportedLocales
        .where((element) => element.key == fl)
        .isNotEmpty) {
      prefs?.setString('forcedLocale', fl.toLanguageTag());
    }
    notifyListeners();
  }

  bool setEqual(Set<String> a, Set<String> b) =>
      a.length == b.length && a.union(b).length == a.length;

  void resetLocaleSafe(BuildContext context) {
    if (context.supportedLocales.any(
      (l) => l.languageCode == context.deviceLocale.languageCode,
    )) {
      context.resetLocale();
    } else {
      context.setLocale(context.fallbackLocale!);
      context.deleteSaveLocale();
    }
  }

  bool get showAppDowngradeError {
    return _getBool('showAppDowngradeError') ?? true;
  }

  set showAppDowngradeError(bool show) {
    prefs?.setBool('showAppDowngradeError', show);
    notifyListeners();
  }

  bool get hideDowngrades {
    return _getBool('hideDowngrades') ?? true;
  }

  set hideDowngrades(bool hide) {
    prefs?.setBool('hideDowngrades', hide);
    notifyListeners();
  }

  bool get tactileFeedbackEnabled {
    return _getBool('tactileFeedbackEnabled') ?? true;
  }

  set tactileFeedbackEnabled(bool val) {
    prefs?.setBool('tactileFeedbackEnabled', val);
    notifyListeners();
  }

  void lightImpact() {
    if (tactileFeedbackEnabled) HapticFeedback.lightImpact();
  }

  void heavyImpact() {
    if (tactileFeedbackEnabled) HapticFeedback.heavyImpact();
  }

  void selectionClick() {
    if (tactileFeedbackEnabled) HapticFeedback.selectionClick();
  }

  bool get includePrereleasesByDefault {
    return _getBool('includePrereleasesByDefault') ?? false;
  }

  set includePrereleasesByDefault(bool val) {
    prefs?.setBool('includePrereleasesByDefault', val);
    notifyListeners();
  }

  bool get removeOnExternalUninstall {
    return _getBool('removeOnExternalUninstall') ?? false;
  }

  set removeOnExternalUninstall(bool value) {
    prefs?.setBool('removeOnExternalUninstall', value);
    notifyListeners();
  }

  bool get checkUpdateOnDetailPage {
    return _getBool('checkUpdateOnDetailPage') ?? false;
  }

  set checkUpdateOnDetailPage(bool value) {
    prefs?.setBool('checkUpdateOnDetailPage', value);
    notifyListeners();
  }

  bool get allowAddingAppsWithoutCheck {
    return _getBool('allowAddingAppsWithoutCheck') ?? false;
  }

  set allowAddingAppsWithoutCheck(bool value) {
    prefs?.setBool('allowAddingAppsWithoutCheck', value);
    notifyListeners();
  }

  bool get enableBackgroundUpdates {
    return _getBool('enableBackgroundUpdates') ?? true;
  }

  set enableBackgroundUpdates(bool val) {
    prefs?.setBool('enableBackgroundUpdates', val);
    notifyListeners();
  }

  bool get enableCertificatePinning {
    return _getBool('enableCertificatePinning') ?? false;
  }

  set enableCertificatePinning(bool enableCertificatePinning) {
    prefs?.setBool('enableCertificatePinning', enableCertificatePinning);
    HttpService.setDefaultCertificatePinning(enableCertificatePinning);
    notifyListeners();
  }

  bool get memoryDclRestricted => DclSupport.isExecmemRestricted;

  bool get useAndroidCertStore {
    return _getBool('useAndroidCertStore') ?? true;
  }

  set useAndroidCertStore(bool value) {
    prefs?.setBool('useAndroidCertStore', value);
    HttpService.setAndroidCertStoreEnabled(value && !memoryDclRestricted);
    notifyListeners();
  }

  bool get socksProxyEnabled => _getBool('socksProxyEnabled') ?? false;

  String get socksProxyHost => _getString('socksProxyHost') ?? '';

  int get socksProxyPort => _getInt('socksProxyPort') ?? 9050;

  String get socksProxyUsername => _getString('socksProxyUsername-creds') ?? '';

  String get socksProxyPassword => _getString('socksProxyPassword-creds') ?? '';

  SocksProxyConfig? get socksProxy => socksProxyEnabled
      ? SocksProxyConfig(
          host: socksProxyHost,
          port: socksProxyPort,
          username: socksProxyUsername,
          password: socksProxyPassword,
        )
      : null;

  set socksProxyEnabled(bool value) {
    prefs?.setBool('socksProxyEnabled', value);
    HttpService.setSocksProxy(socksProxy);
    notifyListeners();
  }

  void setSocksProxySettings({
    required String host,
    required int port,
    required String username,
    required String password,
  }) {
    prefs?.setString('socksProxyHost', host.trim());
    prefs?.setInt('socksProxyPort', port);
    prefs?.setString('socksProxyUsername-creds', username);
    prefs?.setString('socksProxyPassword-creds', password);
    HttpService.setSocksProxy(socksProxy);
    notifyListeners();
  }

  bool get dclWarningShown {
    return _getBool('dclWarningShown') ?? false;
  }

  set dclWarningShown(bool value) {
    prefs?.setBool('dclWarningShown', value);
    notifyListeners();
  }

  BgGuardMode _bgGuardMode(String key, String legacyKey) {
    final stored = _getString(key);
    if (stored != null && BgGuardMode.values.any((m) => m.name == stored)) {
      return BgGuardMode.values.byName(stored);
    }
    final legacy = _getBool(legacyKey);
    if (legacy != null) {
      return legacy ? BgGuardMode.checksOnly : BgGuardMode.checksAndUpdates;
    }
    return BgGuardMode.checksAndUpdates;
  }

  void _setBgGuardMode(String key, BgGuardMode mode) {
    prefs?.setString(key, mode.name);
    notifyListeners();
  }

  BgGuardMode get bgGuardOnWiFi =>
      _bgGuardMode('bgGuardOnWiFi', 'bgUpdatesOnWiFiOnly');

  set bgGuardOnWiFi(BgGuardMode mode) => _setBgGuardMode('bgGuardOnWiFi', mode);

  BgGuardMode get bgGuardWhileCharging =>
      _bgGuardMode('bgGuardWhileCharging', 'bgUpdatesWhileChargingOnly');

  set bgGuardWhileCharging(BgGuardMode mode) =>
      _setBgGuardMode('bgGuardWhileCharging', mode);

  bool get highlightTouchTargets {
    return _getBool('highlightTouchTargets') ?? false;
  }

  set highlightTouchTargets(bool val) {
    prefs?.setBool('highlightTouchTargets', val);
    notifyListeners();
  }

  bool get disableSwipeActions {
    return _getBool('disableSwipeActions') ?? true;
  }

  set disableSwipeActions(bool val) {
    prefs?.setBool('disableSwipeActions', val);
    notifyListeners();
  }

  bool get alwaysUsePhoneLayout {
    return _getBool('alwaysUsePhoneLayout') ?? false;
  }

  set alwaysUsePhoneLayout(bool val) {
    prefs?.setBool('alwaysUsePhoneLayout', val);
    notifyListeners();
  }

  Future<Uri?> getExportDir() async {
    final uriString = _getString('exportDir');
    if (uriString == null) {
      return null;
    }
    if (uriString == kDownloadsExportDir) {
      return Uri.parse(uriString);
    }
    final uri = Uri.parse(uriString);
    // The directory may be temporarily unreadable (e.g. a WebDAV mount not
    // yet available right after a reboot). Keep the stored URI so it can be
    // retried later.
    try {
      if (!(await saf.canRead(uri) ?? false) ||
          !(await saf.canWrite(uri) ?? false)) {
        return null;
      }
    } catch (e) {
      // A revoked grant or unavailable provider can throw from the platform
      // channel; treat it as "not currently available" rather than crashing.
      AppLogger.error(e, message: 'Failed to check export directory access');
      return null;
    }
    return uri;
  }

  /// Switches exports to the MediaStore-backed `Downloads/Obtainium/` folder
  /// for devices without a document-tree picker.
  Future<void> useDownloadsExportDir() async {
    await prefs?.setString('exportDir', kDownloadsExportDir);
    notifyListeners();
  }

  Future<void> pickExportDir() async {
    final existingSAFPerms = (await saf.persistedUriPermissions()) ?? [];
    final currentOneWayDataSyncDir = await getExportDir();
    final Uri? newOneWayDataSyncDir;
    try {
      newOneWayDataSyncDir = await DocumentTreeBridge.instance
          .pickDocumentTree();
    } catch (e) {
      AppLogger.error(e, message: 'Failed to open document tree');
      throw ObtainiumError(tr('noFilePickerAvailable'));
    }
    if (newOneWayDataSyncDir == null) {
      return;
    }
    if (currentOneWayDataSyncDir?.path != newOneWayDataSyncDir.path) {
      unawaited(prefs?.setString('exportDir', newOneWayDataSyncDir.toString()));
      notifyListeners();
    }
    for (var e in existingSAFPerms) {
      if (e.uri != newOneWayDataSyncDir) {
        try {
          await saf.releasePersistableUriPermission(e.uri);
        } catch (err) {
          // The grant may have already been revoked (e.g. by the OS after an
          // app update); releasing it is best-effort cleanup only.
          AppLogger.error(
            err,
            message: 'Failed to release stale URI permission',
          );
        }
      }
    }
  }

  bool get autoExportOnChanges {
    return _getBool('autoExportOnChanges') ?? false;
  }

  set autoExportOnChanges(bool val) {
    prefs?.setBool('autoExportOnChanges', val);
    notifyListeners();
  }

  String? get autoExportFileName => getSettingString('autoExportFileName');

  set autoExportFileName(String? val) {
    final cleaned = val?.replaceAll(RegExp(r'[/\\:*?"<>|]'), '').trim();
    if (cleaned == null || cleaned.isEmpty) {
      prefs?.remove('autoExportFileName');
    } else {
      prefs?.setString('autoExportFileName', cleaned);
    }
    notifyListeners();
  }

  String? get globalApkFilterRegEx => getSettingString('globalApkFilterRegEx');

  set globalApkFilterRegEx(String? val) {
    final cleaned = val?.trim();
    if (cleaned == null || cleaned.isEmpty) {
      prefs?.remove('globalApkFilterRegEx');
    } else {
      prefs?.setString('globalApkFilterRegEx', cleaned);
    }
    notifyListeners();
  }

  String? get globalVersionExtractionRegEx =>
      getSettingString('globalVersionExtractionRegEx');

  set globalVersionExtractionRegEx(String? val) {
    final cleaned = val?.trim();
    if (cleaned == null || cleaned.isEmpty) {
      prefs?.remove('globalVersionExtractionRegEx');
    } else {
      prefs?.setString('globalVersionExtractionRegEx', cleaned);
    }
    notifyListeners();
  }

  String? get globalMatchGroupToUse =>
      getSettingString('globalMatchGroupToUse');

  set globalMatchGroupToUse(String? val) {
    final cleaned = val?.trim();
    if (cleaned == null || cleaned.isEmpty) {
      prefs?.remove('globalMatchGroupToUse');
    } else {
      prefs?.setString('globalMatchGroupToUse', cleaned);
    }
    notifyListeners();
  }

  bool get onlyCheckInstalledOrTrackOnlyApps {
    return _getBool('onlyCheckInstalledOrTrackOnlyApps') ?? false;
  }

  set onlyCheckInstalledOrTrackOnlyApps(bool val) {
    prefs?.setBool('onlyCheckInstalledOrTrackOnlyApps', val);
    notifyListeners();
  }

  bool get checkSystemDisabledApps {
    return _getBool('checkSystemDisabledApps') ?? true;
  }

  set checkSystemDisabledApps(bool val) {
    prefs?.setBool('checkSystemDisabledApps', val);
    notifyListeners();
  }

  bool get collapseGroupsOnStartup {
    return _getBool('collapseGroupsOnStartup') ?? false;
  }

  set collapseGroupsOnStartup(bool val) {
    prefs?.setBool('collapseGroupsOnStartup', val);
    notifyListeners();
  }

  bool get skipBulkUpdateConfirmation {
    return _getBool('skipBulkUpdateConfirmation') ?? false;
  }

  set skipBulkUpdateConfirmation(bool val) {
    prefs?.setBool('skipBulkUpdateConfirmation', val);
    notifyListeners();
  }

  int get minimumUpdateAgeDays {
    return _getInt('minimumUpdateAgeDays') ?? 0;
  }

  set minimumUpdateAgeDays(int val) {
    prefs?.setInt('minimumUpdateAgeDays', val < 0 ? 0 : val);
    notifyListeners();
  }

  int get updateHealthStaleReleaseDays {
    return _getInt('updateHealthStaleReleaseDays') ?? 180;
  }

  set updateHealthStaleReleaseDays(int val) {
    prefs?.setInt('updateHealthStaleReleaseDays', val < 0 ? 0 : val);
    notifyListeners();
  }

  int get updateHealthStaleVersionDays {
    return _getInt('updateHealthStaleVersionDays') ?? 180;
  }

  set updateHealthStaleVersionDays(int val) {
    prefs?.setInt('updateHealthStaleVersionDays', val < 0 ? 0 : val);
    notifyListeners();
  }

  int get updateHealthFailedChecksCount {
    return _getInt('updateHealthFailedChecksCount') ?? 5;
  }

  set updateHealthFailedChecksCount(int val) {
    prefs?.setInt('updateHealthFailedChecksCount', val < 0 ? 0 : val);
    notifyListeners();
  }

  bool get updateHealthArchivedEnabled {
    return _getBool('updateHealthArchivedEnabled') ?? true;
  }

  set updateHealthArchivedEnabled(bool val) {
    prefs?.setBool('updateHealthArchivedEnabled', val);
    notifyListeners();
  }

  int get updateHealthFilteredReleasesCount {
    return _getInt('updateHealthFilteredReleasesCount') ?? 5;
  }

  set updateHealthFilteredReleasesCount(int val) {
    prefs?.setInt('updateHealthFilteredReleasesCount', val < 0 ? 0 : val);
    notifyListeners();
  }

  bool get updateHealthMissingCertHashEnabled {
    return _getBool('updateHealthMissingCertHashEnabled') ?? false;
  }

  set updateHealthMissingCertHashEnabled(bool val) {
    prefs?.setBool('updateHealthMissingCertHashEnabled', val);
    notifyListeners();
  }

  bool get updateHealthMultipleApksEnabled {
    return _getBool('updateHealthMultipleApksEnabled') ?? false;
  }

  set updateHealthMultipleApksEnabled(bool val) {
    prefs?.setBool('updateHealthMultipleApksEnabled', val);
    notifyListeners();
  }

  bool get removeDialogRemoveEntryDefault {
    return _getBool('removeDialogRemoveEntryDefault') ?? true;
  }

  set removeDialogRemoveEntryDefault(bool val) {
    prefs?.setBool('removeDialogRemoveEntryDefault', val);
    notifyListeners();
  }

  bool get removeDialogUninstallDefault {
    return _getBool('removeDialogUninstallDefault') ?? false;
  }

  set removeDialogUninstallDefault(bool val) {
    prefs?.setBool('removeDialogUninstallDefault', val);
    notifyListeners();
  }

  bool get showUpdateHealthIndicator {
    return _getBool('showUpdateHealthIndicator') ?? true;
  }

  set showUpdateHealthIndicator(bool val) {
    prefs?.setBool('showUpdateHealthIndicator', val);
    notifyListeners();
  }

  bool get updateHealthHideNonInstalled {
    return _getBool('updateHealthHideNonInstalled') ?? false;
  }

  set updateHealthHideNonInstalled(bool val) {
    prefs?.setBool('updateHealthHideNonInstalled', val);
    notifyListeners();
  }

  int get exportSettings {
    return _getInt('exportSettings') ?? 1;
  }

  set exportSettings(int val) {
    prefs?.setInt('exportSettings', val > 2 || val < 0 ? 1 : val);
    notifyListeners();
  }

  bool get exportInstalledOnly {
    return _getBool('exportInstalledOnly') ?? false;
  }

  set exportInstalledOnly(bool val) {
    prefs?.setBool('exportInstalledOnly', val);
    notifyListeners();
  }

  bool get parallelDownloads {
    return _getBool('parallelDownloads') ?? true;
  }

  set parallelDownloads(bool val) {
    prefs?.setBool('parallelDownloads', val);
    notifyListeners();
  }

  AppListDensity get appListDensity {
    final stored = _getString('appListDensity');
    if (stored != null && AppListDensity.values.any((d) => d.name == stored)) {
      return AppListDensity.values.byName(stored);
    }
    return AppListDensity.standard;
  }

  set appListDensity(AppListDensity val) {
    prefs?.setString('appListDensity', val.name);
    notifyListeners();
  }

  List<String> get searchDeselected {
    return prefs?.getStringList('searchDeselected') ??
        SourceProvider().sources
            .where((source) => source.canSearch)
            .expand(
              (source) => source.searchProfiles.map((profile) => profile.id),
            )
            .toList();
  }

  set searchDeselected(List<String> list) {
    prefs?.setStringList('searchDeselected', list);
    notifyListeners();
  }

  ActionBannerMode get actionBannerMode {
    final stored = prefs?.getString('actionBannerMode');
    if (stored != null &&
        ActionBannerMode.values.any((m) => m.name == stored)) {
      return ActionBannerMode.values.byName(stored);
    }
    final legacyBool = _getBool('showActionBannerForUpdateOnly');
    if (legacyBool != null) {
      return legacyBool ? ActionBannerMode.updatesOnly : ActionBannerMode.all;
    }
    return ActionBannerMode.updatesOnly;
  }

  set actionBannerMode(ActionBannerMode mode) {
    prefs?.setString('actionBannerMode', mode.name);
    notifyListeners();
  }

  VerificationShareMode get verificationShareMode {
    final stored = _getString('verificationShareMode');
    if (stored != null &&
        VerificationShareMode.values.any((m) => m.name == stored)) {
      return VerificationShareMode.values.byName(stored);
    }
    return _getBool('beforeNewInstallsShareToAppVerifier') == false
        ? VerificationShareMode.none
        : VerificationShareMode.verifiedApps;
  }

  set verificationShareMode(VerificationShareMode mode) {
    prefs?.setString('verificationShareMode', mode.name);
    notifyListeners();
  }

  Future<void> defaultLegacyVerifierUsersToAnyApp({
    required bool isFirstRun,
    required Future<bool> Function() legacyVerifierInstalled,
  }) async {
    if (_getBool('legacyVerifierCheckDone') == true) return;
    if (!isFirstRun &&
        _getString('verificationShareMode') == null &&
        _getBool('beforeNewInstallsShareToAppVerifier') != false &&
        await legacyVerifierInstalled()) {
      verificationShareMode = VerificationShareMode.anyApp;
    }
    await prefs?.setBool('legacyVerifierCheckDone', true);
  }

  /// Warn (and require confirmation) when a downloaded APK's signing
  /// certificate differs from the installed app's certificate. User-provided
  /// expected hashes are enforced regardless of this setting.
  bool get verifySigningCertHashes {
    return _getBool('verifySigningCertHashes') ?? true;
  }

  set verifySigningCertHashes(bool val) {
    prefs?.setBool('verifySigningCertHashes', val);
    notifyListeners();
  }

  bool get shizukuPretendToBeGooglePlay {
    return _getBool('shizukuPretendToBeGooglePlay') ?? false;
  }

  set shizukuPretendToBeGooglePlay(bool val) {
    prefs?.setBool('shizukuPretendToBeGooglePlay', val);
    notifyListeners();
  }
}
