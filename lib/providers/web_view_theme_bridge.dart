import 'package:flutter/services.dart';
import 'package:obtainium/core/logging/app_logger.dart';

class WebViewThemeBridge {
  WebViewThemeBridge._();

  static final WebViewThemeBridge instance = WebViewThemeBridge._();

  static const MethodChannel _channel = MethodChannel(
    'dev.imranr.obtainium/web_view_theme',
  );

  Future<void> setDark(bool dark) async {
    try {
      await _channel.invokeMethod<void>('setDark', dark);
    } on MissingPluginException {
      return;
    } on PlatformException catch (e) {
      AppLogger.warn('WebView theme update failed: ${e.code} ${e.message}');
    }
  }
}
