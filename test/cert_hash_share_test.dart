import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/app_detail_widgets.dart';
import 'package:obtainium/utils/signing_cert_utils.dart';

const _shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
const _packageName = 'dev.imranr.obtainium';
const _hash =
    'B3:53:60:1F:6A:1D:5F:D6:60:3A:E2:F5:0B:E8:0C:F3:'
    '01:36:7B:86:B6:AB:8B:1F:66:24:3D:A9:6C:D5:73:62';

Future<void> _pumpHash(WidgetTester tester) => tester.pumpWidget(
  const MaterialApp(
    home: Scaffold(
      body: CertificateHashText(packageName: _packageName, hash: _hash),
    ),
  ),
);

void main() {
  test('share text is the package name and the hash on separate lines', () {
    expect(certHashShareText(_packageName, _hash), '$_packageName\n$_hash');
  });

  testWidgets('tapping a hash opens the share sheet with that text', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _shareChannel,
      (call) async {
        calls.add(call);
        return 'dev.fluttercommunity.plus/share/unavailable';
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _shareChannel,
        null,
      ),
    );
    await _pumpHash(tester);
    expect(calls, isEmpty);

    await tester.tap(find.text(_hash));
    await tester.pumpAndSettle();

    expect(calls, hasLength(1));
    expect(calls.single.method, 'share');
    expect((calls.single.arguments as Map)['text'], '$_packageName\n$_hash');
  });

  testWidgets('long-pressing a hash still copies only the hash', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await _pumpHash(tester);
    expect(copied, isNull);

    await tester.longPress(find.text(_hash));
    await tester.pumpAndSettle();

    expect(copied, _hash);
  });
}
