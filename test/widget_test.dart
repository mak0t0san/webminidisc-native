// App shell smoke test.

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:webminidisc_native/main.dart';

void main() {
  testWidgets('app shell renders', (WidgetTester tester) async {
    await tester.pumpWidget(const WmdApp());
    await tester.pump();

    expect(find.text('Web MiniDisc Pro (Native)'), findsOneWidget);
    // No device connected yet: welcome view with rescan affordance.
    expect(find.byIcon(Icons.refresh), findsOneWidget);
  });

  // Requires a connected NetMD device (libusb from the package root).
  testWidgets('device tile tap connects and lists the disc',
      (WidgetTester tester) async {
    await tester.pumpWidget(const WmdApp());
    await tester.pump();
    expect(find.text('Sony MZ-NE410/NF520D'), findsOneWidget);

    await tester.tap(find.text('Sony MZ-NE410/NF520D'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.textContaining('Disc: present'), findsOneWidget);
    expect(find.textContaining('Rebelution'), findsOneWidget);

    // Unmount so the status poll timer is cancelled.
    await tester.pumpWidget(const SizedBox.shrink());
  });
}