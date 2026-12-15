import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:obtainium/custom_errors.dart';

class ApkLabelAndIcon {
  final String packageName;
  final String label;
  final Uint8List icon;

  const ApkLabelAndIcon({
    required this.packageName,
    required this.label,
    required this.icon,
  });
}

class ApkInfoBridge {
  ApkInfoBridge._();

  static final ApkInfoBridge instance = ApkInfoBridge._();

  static const MethodChannel _channel = MethodChannel(
    'dev.imranr.obtainium/apk_info',
  );

  Future<ApkLabelAndIcon> readLabelAndIcon(String apkPath) async {
    final Map<String, dynamic>? raw;
    try {
      raw = await _channel.invokeMapMethod<String, dynamic>(
        'readLabelAndIcon',
        {'path': apkPath},
      );
    } on MissingPluginException {
      throw ObtainiumError(tr('apkLabelAndIconUnreadable'));
    } on PlatformException catch (e) {
      throw ObtainiumError(
        '${tr('apkLabelAndIconUnreadable')} (${e.code}: ${e.message})',
      );
    }
    final packageName = raw?['packageName'];
    final label = raw?['label'];
    final icon = raw?['icon'];
    if (packageName is! String ||
        packageName.isEmpty ||
        label is! String ||
        icon is! Uint8List ||
        icon.isEmpty) {
      throw ObtainiumError(tr('apkLabelAndIconUnreadable'));
    }
    return ApkLabelAndIcon(packageName: packageName, label: label, icon: icon);
  }
}
