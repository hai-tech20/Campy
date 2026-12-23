import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

class InteractiveText extends StatefulWidget {
  const InteractiveText({
    super.key,
    required this.text,
    required this.style,
    this.maxLines,
    this.overflow,
    this.onOpenLink,
    this.onOpenMention,
    this.textWidthBasis = TextWidthBasis.parent,
  });

  final String text;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final ValueChanged<String>? onOpenLink;
  final ValueChanged<String>? onOpenMention;
  final TextWidthBasis textWidthBasis;

  @override
  State<InteractiveText> createState() => _InteractiveTextState();
}

class _InteractiveTextState extends State<InteractiveText> {
  static final _urlPattern = RegExp(
    r'(?:https?://|www\.|mailto:|tel:)[^\s<>]+|(?:[A-Za-z0-9-]+\.)+[A-Za-z]{2,}(?:/[^\s<>]*)?',
    caseSensitive: false,
  );
  static final _emailPattern = RegExp(
    r'(?<![A-Za-z0-9._%+-])[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}(?![A-Za-z0-9_-])',
  );
  static final _mentionPattern = RegExp(
    r'(?<![A-Za-z0-9._@])@([A-Za-z0-9][A-Za-z0-9._]{1,22}[A-Za-z0-9])',
  );
  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  TapGestureRecognizer _recognizer(VoidCallback onTap) {
    final recognizer = TapGestureRecognizer()..onTap = onTap;
    _recognizers.add(recognizer);
    return recognizer;
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final spans = <TextSpan>[];
    var cursor = 0;
    while (cursor < widget.text.length) {
      final url = _firstMatch(_urlPattern, cursor);
      final email = _firstMatch(_emailPattern, cursor);
      final mention = _firstMatch(_mentionPattern, cursor);
      final match = _earlier(_earlier(url, email), mention);
      if (match == null) {
        spans.add(TextSpan(text: widget.text.substring(cursor)));
        break;
      }

      if (match.start > cursor) {
        spans.add(TextSpan(text: widget.text.substring(cursor, match.start)));
      }

      if (identical(match, url) || identical(match, email)) {
        var link = match.group(0)!;
        while (link.isNotEmpty && '.,!?;:)]}'.contains(link[link.length - 1])) {
          link = link.substring(0, link.length - 1);
        }
        if (link.isEmpty) {
          spans.add(TextSpan(text: match.group(0)));
          cursor = match.end;
          continue;
        }
        final displayEnd = match.start + link.length;
        spans.add(
          TextSpan(
            text: link,
            style: TextStyle(
              color: const Color(0xFF1687E8),
              decoration: TextDecoration.underline,
              decorationColor: const Color(0xFF1687E8),
            ),
            recognizer: _recognizer(
              () => widget.onOpenLink?.call(
                identical(match, email) ? 'mailto:$link' : link,
              ),
            ),
          ),
        );
        if (displayEnd < match.end) {
          spans.add(
            TextSpan(text: widget.text.substring(displayEnd, match.end)),
          );
        }
        cursor = match.end;
      } else {
        final username = match.group(1)!.toLowerCase();
        final mentionText = match.group(0)!;
        spans.add(
          TextSpan(
            text: mentionText,
            style: const TextStyle(
              color: Color(0xFF138A9E),
              fontWeight: FontWeight.w700,
            ),
            recognizer: _recognizer(() => widget.onOpenMention?.call(username)),
          ),
        );
        cursor = match.end;
      }
    }

    return Text.rich(
      TextSpan(style: widget.style, children: spans),
      maxLines: widget.maxLines,
      overflow: widget.overflow ?? TextOverflow.clip,
      textWidthBasis: widget.textWidthBasis,
    );
  }

  RegExpMatch? _firstMatch(RegExp pattern, int from) {
    for (final match in pattern.allMatches(widget.text)) {
      if (match.start >= from) return match;
    }
    return null;
  }

  RegExpMatch? _earlier(RegExpMatch? first, RegExpMatch? second) {
    if (first == null) return second;
    if (second == null) return first;
    return first.start <= second.start ? first : second;
  }
}
