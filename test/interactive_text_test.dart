import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:campy/widgets/interactive_text.dart';

void main() {
  testWidgets('plain email addresses open a mailto link', (tester) async {
    final openedLinks = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InteractiveText(
            text: 'Contact support@example.com for help.',
            style: const TextStyle(),
            onOpenLink: openedLinks.add,
          ),
        ),
      ),
    );

    final richText = tester.widget<RichText>(
      find.descendant(
        of: find.byType(InteractiveText),
        matching: find.byType(RichText),
      ),
    );
    final spans = <TextSpan>[];
    void collectSpans(InlineSpan span) {
      if (span is! TextSpan) return;
      spans.add(span);
      for (final child in span.children ?? const <InlineSpan>[]) {
        collectSpans(child);
      }
    }

    collectSpans(richText.text);
    final emailSpan = spans.firstWhere(
      (span) => span.text == 'support@example.com',
      orElse: () => throw StateError(
        'Email span missing: ${spans.map((span) => span.text).toList()}',
      ),
    );
    (emailSpan.recognizer as TapGestureRecognizer).onTap!();

    expect(openedLinks, ['mailto:support@example.com']);
  });
}
