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

/// Tracks the brightness last applied to the native WebView theme.
class WebViewThemeTracker {
  bool? _dark;

  bool? get dark => _dark;

  /// Records [dark] and returns true when an existing WebView controller should
  /// be recreated to pick up the new theme.
  bool update(bool dark) {
    final previous = _dark;
    _dark = dark;
    return previous != null && previous != dark;
  }
}
