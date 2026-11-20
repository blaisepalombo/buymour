import 'package:buymour2/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('tapping outside a text box puts the keyboard away', (
    tester,
  ) async {
    var buttonTaps = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => DismissKeyboardOnTap(child: child!),
        home: Scaffold(
          body: Column(
            children: [
              const TextField(key: Key('field')),
              const SizedBox(height: 200),
              TextButton(
                onPressed: () => buttonTaps++,
                child: const Text('Next'),
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);

    // Empty space between the field and the button.
    await tester.tapAt(const Offset(400, 150));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isFalse);

    // Buttons still get their taps.
    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    await tester.tap(find.text('Next'));
    await tester.pump();
    expect(buttonTaps, 1);
  });
}
