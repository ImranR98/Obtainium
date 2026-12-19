import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/providers/web_view_theme_bridge.dart';

void main() {
  const channel = MethodChannel('dev.imranr.obtainium/web_view_theme');

  testWidgets('sends the requested brightness to the platform', (tester) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    await WebViewThemeBridge.instance.setDark(true);
    await WebViewThemeBridge.instance.setDark(false);
    expect(calls.map((c) => c.method), ['setDark', 'setDark']);
    expect(calls.map((c) => c.arguments), [true, false]);
  });

  testWidgets('ignores platform errors', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => throw PlatformException(code: 'FAILED'),
    );
    await WebViewThemeBridge.instance.setDark(true);
  });

  test('theme tracker reports when a controller should be recreated', () {
    final tracker = WebViewThemeTracker();
    expect(tracker.dark, isNull);
    expect(tracker.update(false), isFalse);
    expect(tracker.dark, isFalse);
    expect(tracker.update(false), isFalse);
    expect(tracker.update(true), isTrue);
    expect(tracker.dark, isTrue);
    expect(tracker.update(true), isFalse);
  });
}
