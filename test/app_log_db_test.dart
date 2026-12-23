import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/core/logging/app_log_db.dart';

void main() {
  test('log entries keep at most maxMessageLength characters', () {
    final long = LogEntry(
      message: 'x' * (LogEntry.maxMessageLength + 1),
      level: AppLogLevel.warning,
    );
    final short = LogEntry(message: 'short', level: AppLogLevel.info);

    expect(long.message.length, LogEntry.maxMessageLength);
    expect(short.message, 'short');
  });
}
