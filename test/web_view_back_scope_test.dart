import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/components/web_view_back_scope.dart';

void main() {
  Future<void> pumpPage(
    WidgetTester tester, {
    required ValueNotifier<bool> canGoBack,
    required VoidCallback onBack,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ValueListenableBuilder<bool>(
                  valueListenable: canGoBack,
                  builder: (_, value, _) => WebViewBackScope(
                    canGoBack: value,
                    onBack: onBack,
                    child: const Text('page'),
                  ),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('Back goes back in web history instead of closing the page', (
    tester,
  ) async {
    var backs = 0;
    final canGoBack = ValueNotifier(true);
    await pumpPage(tester, canGoBack: canGoBack, onBack: () => backs++);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(backs, 1);
    expect(find.text('page'), findsOneWidget);
  });

  testWidgets('Back closes the page when there is no web history', (
    tester,
  ) async {
    var backs = 0;
    final canGoBack = ValueNotifier(true);
    await pumpPage(tester, canGoBack: canGoBack, onBack: () => backs++);
    canGoBack.value = false;
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(backs, 0);
    expect(find.text('page'), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });
}
