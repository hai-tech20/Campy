import 'package:flutter/material.dart';

/// A button that runs an async action and shows a spinner while it is busy.
///
/// Tapping it sets its own internal loading state, awaits [onPressed] and then
/// clears the state. While busy the button is disabled and the leading icon is
/// replaced by a small [CircularProgressIndicator]. It is safe to use with a
/// null [onPressed]: the button is simply rendered disabled.
class CampyLoadingButton extends StatefulWidget {
  const CampyLoadingButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.style,
    this.expand = true,
    this.filled = true,
  });

  final String label;
  final Future<void> Function()? onPressed;
  final IconData? icon;
  final ButtonStyle? style;
  final bool expand;
  final bool filled;

  @override
  State<CampyLoadingButton> createState() => _CampyLoadingButtonState();
}

class _CampyLoadingButtonState extends State<CampyLoadingButton> {
  bool _loading = false;

  Future<void> _handlePressed() async {
    final action = widget.onPressed;
    if (_loading || action == null) return;
    setState(() => _loading = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ButtonStyle baseStyle = widget.style ?? const ButtonStyle();
    final ButtonStyle effectiveStyle = widget.expand
        ? baseStyle.merge(
            FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
          )
        : baseStyle;

    final Widget? leading;
    if (_loading) {
      leading = SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: widget.filled ? Colors.white : null,
        ),
      );
    } else if (widget.icon != null) {
      leading = Icon(widget.icon);
    } else {
      leading = null;
    }

    final Widget child = Text(widget.label);
    final VoidCallback? onPressed =
        widget.onPressed == null ? null : _handlePressed;

    if (leading == null) {
      return widget.filled
          ? FilledButton(
              onPressed: onPressed,
              style: effectiveStyle,
              child: child,
            )
          : OutlinedButton(
              onPressed: onPressed,
              style: effectiveStyle,
              child: child,
            );
    }

    return widget.filled
        ? FilledButton.icon(
            onPressed: onPressed,
            style: effectiveStyle,
            icon: leading,
            label: child,
          )
        : OutlinedButton.icon(
            onPressed: onPressed,
            style: effectiveStyle,
            icon: leading,
            label: child,
          );
  }
}
