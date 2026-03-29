// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aarontool/main.dart';

void main() {
  testWidgets('GPS alarm page renders core actions', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const AaronToolApp(initialThemeMode: ThemeMode.system),
    );
    await tester.pump();

    expect(find.text('aarontool GPS 定位鬧鐘'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });
}
