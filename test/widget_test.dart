import 'package:babysense_ai/app/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('BabySenseApp renders splash screen', (WidgetTester tester) async {
    await tester.pumpWidget(
      const ProviderScope(child: BabySenseApp()),
    );

    expect(find.text('BabySense AI'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
  });
}
