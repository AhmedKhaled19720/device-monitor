import 'package:flutter_test/flutter_test.dart';

import 'package:device_monitor/main.dart';

void main() {
  testWidgets('DeviceMonitorApp smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const DeviceMonitorApp());
    expect(find.byType(DeviceMonitorApp), findsOneWidget);
  });
}
