import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/src/localization.dart';
import 'package:easy_localization/src/translations.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/main.dart';
import 'package:obtainium/providers/notifications_provider.dart';

const _error = 'com.example.app: HTTP 404';
const _response = NotificationResponse(
  notificationResponseType: NotificationResponseType.selectedNotification,
  payload: 'Error checking for updates\n$_error',
);

class _FakeNotificationsPlugin implements FlutterLocalNotificationsPlugin {
  DidReceiveNotificationResponseCallback? onResponse;

  @override
  Future<bool?> initialize({
    required InitializationSettings settings,
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
    DidReceiveBackgroundNotificationResponseCallback?
    onDidReceiveBackgroundNotificationResponse,
  }) async {
    onResponse = onDidReceiveNotificationResponse;
    return true;
  }

  @override
  Future<NotificationAppLaunchDetails?>
  getNotificationAppLaunchDetails() async {
    return const NotificationAppLaunchDetails(
      true,
      notificationResponse: _response,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(
        jsonDecode(File('assets/translations/en.json').readAsStringSync())
            as Map<String, dynamic>,
      ),
    );
  });

  Future<void> pumpHome(WidgetTester tester) {
    return tester.pumpWidget(
      MaterialApp(
        navigatorKey: appNavigatorKey,
        home: const Scaffold(body: Text('home')),
      ),
    );
  }

  testWidgets('dismissing the error dialog after a notification launch '
      'returns to the home page (#2559)', (tester) async {
    await pumpHome(tester);
    final provider = NotificationsProvider()
      ..notifications = _FakeNotificationsPlugin();

    await provider.checkLaunchByNotif();
    await tester.pumpAndSettle();
    expect(find.text(_error), findsOneWidget);

    await tester.tap(find.text('Okay'));
    await tester.pumpAndSettle();
    expect(find.text(_error), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('the error dialog from a notification tap is shown over the '
      'home page (#2559)', (tester) async {
    await pumpHome(tester);
    final plugin = _FakeNotificationsPlugin();
    final provider = NotificationsProvider()..notifications = plugin;
    await provider.initialize();

    plugin.onResponse!(_response);
    await tester.pumpAndSettle();
    expect(find.text(_error), findsOneWidget);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('a long error in the notification dialog can be scrolled '
      '(#2559)', (tester) async {
    tester.view.physicalSize = const Size(400, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpHome(tester);
    final plugin = _FakeNotificationsPlugin();
    final provider = NotificationsProvider()..notifications = plugin;
    await provider.initialize();
    final error = List.generate(40, (i) => 'app$i: HTTP 404').join('\n');

    plugin.onResponse!(
      NotificationResponse(
        notificationResponseType: NotificationResponseType.selectedNotification,
        payload: 'Error checking for updates\n$error',
      ),
    );
    await tester.pumpAndSettle();
    final top = tester.getTopLeft(find.text(error));

    await tester.dragFrom(top + const Offset(10, 10), const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text(error)).dy, lessThan(top.dy));
  });
}
