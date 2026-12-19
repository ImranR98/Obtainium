import 'package:material_ui/material_ui.dart';

class WebViewBackScope extends StatelessWidget {
  const WebViewBackScope({
    super.key,
    required this.canGoBack,
    required this.onBack,
    required this.child,
  });

  final bool canGoBack;
  final VoidCallback onBack;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !canGoBack,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        onBack();
      },
      child: child,
    );
  }
}
