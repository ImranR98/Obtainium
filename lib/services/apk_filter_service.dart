// APK file detection, filtering, and architecture selection.

import 'package:device_info_plus/device_info_plus.dart';

// ========================================================================
// ApkFilterService — APK file detection, filtering, and arch-splitting.
// ========================================================================

class ApkFilterService {
  static const List<String> apkContainerExtensions = [
    '.apk',
    '.xapk',
    '.apkm',
    '.apks',
  ];

  static const List<String> archiveExtensions = ['.zip'];

  static const List<String> tarballExtensions = [
    '.tar.gz',
    '.tgz',
    '.tar.bz2',
    '.tar.xz',
  ];

  static bool isApkOrContainerFile(
    String name, {
    bool includeArchives = false,
    bool includeTarballs = false,
  }) {
    final lower = name.toLowerCase();
    bool endsWithAny(List<String> exts) => exts.any(lower.endsWith);
    return endsWithAny(apkContainerExtensions) ||
        (includeArchives && endsWithAny(archiveExtensions)) ||
        (includeTarballs && endsWithAny(tarballExtensions));
  }

  /// Separates the URLs of a split APK set stored in a single `apkUrls` value
  /// (base first, splits after). A newline cannot appear in a legal URL, so it
  /// cannot collide with real URLs.
  static const String multiApkUrlSeparator = '\n';

  static List<String> splitMultiApkUrl(String value) {
    if (value.isEmpty) return [];
    return value.contains(multiApkUrlSeparator)
        ? value.split(multiApkUrlSeparator).where((e) => e.isNotEmpty).toList()
        : [value];
  }

  static String joinMultiApkUrl(Iterable<String> urls) =>
      urls.join(multiApkUrlSeparator);

  List<MapEntry<String, String>> getApkUrlsFromUrls(List<String> urls) =>
      urls.map((e) {
        final segments = e.split('/').where((el) => el.trim().isNotEmpty);
        final apkSegs = segments.where((s) => isApkOrContainerFile(s));
        return MapEntry(apkSegs.isNotEmpty ? apkSegs.last : segments.last, e);
      }).toList();

  List<MapEntry<String, String>> filterApks(
    List<MapEntry<String, String>> apkUrls,
    String? apkFilterRegEx,
    bool? invert,
  ) {
    if (apkFilterRegEx?.isNotEmpty == true) {
      final reg = RegExp(apkFilterRegEx!);
      apkUrls = apkUrls.where((element) {
        final hasMatch = reg.hasMatch(element.key);
        return invert == true ? !hasMatch : hasMatch;
      }).toList();
    }
    return apkUrls;
  }

  /// Non-canonical ABI names commonly used in APK filenames, mapped to the
  /// canonical device ABI strings they correspond to (see #3249).
  static const Map<String, List<String>> abiNameAliases = {
    'arm64-v8a': ['aarch64', 'arm64'],
    'armeabi-v7a': ['armv7', 'armeabi'],
    'x86_64': ['x64'],
  };

  static RegExp _abiRegex(String abi) {
    final variants = [abi, ...?abiNameAliases[abi]];
    return RegExp('.*(?:${variants.join('|')}).*', caseSensitive: false);
  }

  static const List<String> _knownAbis = [
    'arm64-v8a',
    'armeabi-v7a',
    'x86_64',
    'x86',
  ];

  static bool _isUniversal(String name) =>
      name.toLowerCase().contains('universal') &&
      !_knownAbis.any((abi) => _abiRegex(abi).hasMatch(name));

  /// Universal APKs first, then by the device's ABI preference. Others keep
  /// their order at the end.
  List<MapEntry<String, String>> sortApksByArch(
    List<MapEntry<String, String>> apkUrls,
    List<String> abis,
  ) {
    int rank(String name) {
      if (_isUniversal(name)) return -1;
      final index = abis.indexWhere((abi) => _abiRegex(abi).hasMatch(name));
      return index < 0 ? abis.length : index;
    }

    return [
      for (var r = -1; r <= abis.length; r++)
        ...apkUrls.where((e) => rank(e.key) == r),
    ];
  }

  Future<List<MapEntry<String, String>>> filterApksByArch(
    List<MapEntry<String, String>> apkUrls,
    List<String> abis,
  ) async {
    if (apkUrls.length > 1) {
      for (var abi in abis) {
        final abiRegex = _abiRegex(abi);
        final urls2 = apkUrls
            .where((element) => abiRegex.hasMatch(element.key))
            .toList();
        if (urls2.isNotEmpty && urls2.length < apkUrls.length) {
          // Universal APKs are compatible with every ABI, so keep them as an
          // alternative instead of hiding them. Put them first so the
          // ABI-specific match stays last and remains the default selection.
          final universal = apkUrls.where(
            (element) =>
                _isUniversal(element.key) &&
                !urls2.any((match) => match.value == element.value),
          );
          apkUrls = [...universal, ...urls2];
          break;
        }
      }
    }
    return apkUrls;
  }

  int preferredApkIndexForArchFilter(
    List<MapEntry<String, String>> apkUrls,
    int preferredIndex,
    List<String> abis,
  ) {
    if (preferredIndex < 0 || preferredIndex >= apkUrls.length) {
      return preferredIndex;
    }
    final preferredKey = apkUrls[preferredIndex].key;
    if (abis.any((abi) => _abiRegex(abi).hasMatch(preferredKey))) {
      return preferredIndex;
    }
    if (!preferredKey.toLowerCase().contains('universal')) {
      return preferredIndex;
    }
    for (final abi in abis) {
      final abiRegex = _abiRegex(abi);
      final index = apkUrls.indexWhere((e) => abiRegex.hasMatch(e.key));
      if (index >= 0) return index;
    }
    return preferredIndex;
  }
}

/// Delegates to [ApkFilterService.getApkUrlsFromUrls].
List<MapEntry<String, String>> getApkUrlsFromUrls(List<String> urls) =>
    ApkFilterService().getApkUrlsFromUrls(urls);

/// Delegates to [ApkFilterService.splitMultiApkUrl].
List<String> splitMultiApkUrl(String value) =>
    ApkFilterService.splitMultiApkUrl(value);

/// Delegates to [ApkFilterService.joinMultiApkUrl].
String joinMultiApkUrl(Iterable<String> urls) =>
    ApkFilterService.joinMultiApkUrl(urls);

/// Delegates to [ApkFilterService.filterApksByArch].
Future<List<MapEntry<String, String>>> filterApksByArch(
  List<MapEntry<String, String>> apkUrls,
) async {
  final abis = (await DeviceInfoPlugin().androidInfo).supportedAbis;
  return ApkFilterService().filterApksByArch(apkUrls, abis);
}

Future<int> resolvePreferredApkIndexForArchFilter(
  List<MapEntry<String, String>> apkUrls,
  int preferredIndex,
) async {
  final abis = (await DeviceInfoPlugin().androidInfo).supportedAbis;
  return ApkFilterService().preferredApkIndexForArchFilter(
    apkUrls,
    preferredIndex,
    abis,
  );
}

/// Delegates to [ApkFilterService.filterApks].
List<MapEntry<String, String>> filterApks(
  List<MapEntry<String, String>> apkUrls,
  String? apkFilterRegEx,
  bool? invert,
) => ApkFilterService().filterApks(apkUrls, apkFilterRegEx, invert);
