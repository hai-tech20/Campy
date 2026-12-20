import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/storage_service.dart';
import 'cached_image.dart';

class MentionAutocompleteField extends StatefulWidget {
  const MentionAutocompleteField({
    super.key,
    required this.client,
    required this.controller,
    required this.decoration,
    this.minLines,
    this.maxLines = 1,
    this.textInputAction,
    this.onSubmitted,
    this.onChanged,
    this.autofocus = false,
    this.inputFormatters,
  });

  final SupabaseClient client;
  final TextEditingController controller;
  final InputDecoration decoration;
  final int? minLines;
  final int? maxLines;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final bool autofocus;
  final List<TextInputFormatter>? inputFormatters;

  @override
  State<MentionAutocompleteField> createState() =>
      _MentionAutocompleteFieldState();
}

class _MentionAutocompleteFieldState extends State<MentionAutocompleteField> {
  final _layerLink = LayerLink();
  final _focusNode = FocusNode();
  OverlayEntry? _overlay;
  Timer? _debounce;
  _MentionQuery? _activeQuery;
  List<Map<String, dynamic>> _profiles = const [];
  Object? _searchError;
  bool _searching = false;
  int _requestVersion = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_updateQuery);
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant MentionAutocompleteField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_updateQuery);
      widget.controller.addListener(_updateQuery);
      _updateQuery();
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    widget.controller.removeListener(_updateQuery);
    _focusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    _removeOverlay();
    super.dispose();
  }

  void _onFocusChanged() {
    if (_focusNode.hasFocus) {
      _updateQuery();
    } else {
      _activeQuery = null;
      _removeOverlay();
    }
  }

  _MentionQuery? _readActiveQuery() {
    final text = widget.controller.text;
    final selection = widget.controller.selection;
    final cursor = selection.isValid
        ? selection.extentOffset.clamp(0, text.length).toInt()
        : text.length;
    final prefix = text.substring(0, cursor);
    final match = RegExp(
      r'(^|[^A-Za-z0-9._@])@([A-Za-z0-9._]{0,24})$',
    ).firstMatch(prefix);
    if (match == null) return null;
    final boundary = match.group(1) ?? '';
    return _MentionQuery(
      start: match.start + boundary.length,
      end: cursor,
      text: match.group(2)!.toLowerCase(),
    );
  }

  void _updateQuery() {
    if (!mounted || !_focusNode.hasFocus) return;
    final next = _readActiveQuery();
    if (next == null) {
      _activeQuery = null;
      _requestVersion++;
      _debounce?.cancel();
      _removeOverlay();
      return;
    }

    final previous = _activeQuery;
    _activeQuery = next;
    if (previous?.text == next.text) {
      _overlay?.markNeedsBuild();
      return;
    }

    final version = ++_requestVersion;
    _profiles = const [];
    _searchError = null;
    _searching = true;
    _showOverlay();
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 220), () {
      unawaited(_searchProfiles(next, version));
    });
  }

  Future<void> _searchProfiles(_MentionQuery query, int version) async {
    try {
      var request = widget.client
          .from('public_profiles')
          .select('id,name,username,photo_url');
      final currentUserId = widget.client.auth.currentUser?.id;
      if (currentUserId != null) {
        request = request.neq('id', currentUserId);
      }
      if (query.text.isNotEmpty) {
        request = request.ilike('username', '${query.text}%');
      }
      final rows = await request.order('username').limit(8);
      if (!mounted || version != _requestVersion) return;
      _profiles = rows;
      _searching = false;
      _overlay?.markNeedsBuild();
    } catch (error) {
      if (!mounted || version != _requestVersion) return;
      _searchError = error;
      _searching = false;
      _overlay?.markNeedsBuild();
    }
  }

  void _showOverlay() {
    if (_overlay == null) {
      _overlay = OverlayEntry(builder: _buildSuggestions);
      Overlay.of(context, rootOverlay: true).insert(_overlay!);
    } else {
      _overlay!.markNeedsBuild();
    }
  }

  void _removeOverlay() {
    _overlay?.remove();
    _overlay = null;
  }

  Widget _buildSuggestions(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final width = math.min(MediaQuery.sizeOf(context).width - 24, 320.0);
    return Positioned(
      width: width,
      child: CompositedTransformFollower(
        link: _layerLink,
        showWhenUnlinked: false,
        targetAnchor: Alignment.topLeft,
        followerAnchor: Alignment.bottomLeft,
        offset: const Offset(0, -8),
        child: Material(
          elevation: 12,
          color: scheme.surface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: scheme.outlineVariant),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 248),
            child: _searching
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(18),
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                : _searchError != null
                ? Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      'Could not load suggestions. Check your connection and try again.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  )
                : _profiles.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      _activeQuery?.text.isEmpty == true
                          ? 'Type a username to search.'
                          : 'No matching usernames found.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    shrinkWrap: true,
                    itemCount: _profiles.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final profile = _profiles[index];
                      final username = profile['username'] as String?;
                      if (username == null) return const SizedBox.shrink();
                      final photo = profile['photo_url'] as String?;
                      final photoUrl = photo == null
                          ? null
                          : widget.client.storage
                                .from(StorageService.bucket)
                                .getPublicUrl(photo);
                      return ListTile(
                        dense: true,
                        leading: CircleAvatar(
                          radius: 19,
                          backgroundImage: photoUrl == null
                              ? null
                              : campyImageProvider(photoUrl),
                          child: photoUrl == null
                              ? const Icon(Icons.person_outline_rounded)
                              : null,
                        ),
                        title: Text(
                          profile['name'] as String? ?? 'Campus member',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text('@$username'),
                        onTap: () => _select(username),
                      );
                    },
                  ),
          ),
        ),
      ),
    );
  }

  void _select(String username) {
    final active = _activeQuery;
    if (active == null) return;
    final text = widget.controller.text;
    final replacement = '@$username ';
    final updated = text.replaceRange(active.start, active.end, replacement);
    widget.controller.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(
        offset: active.start + replacement.length,
      ),
    );
    _focusNode.requestFocus();
    _removeOverlay();
  }

  @override
  Widget build(BuildContext context) => CompositedTransformTarget(
    link: _layerLink,
    child: TextField(
      controller: widget.controller,
      focusNode: _focusNode,
      minLines: widget.minLines,
      maxLines: widget.maxLines,
      textInputAction: widget.textInputAction,
      onSubmitted: widget.onSubmitted,
      onChanged: widget.onChanged,
      autofocus: widget.autofocus,
      inputFormatters: widget.inputFormatters,
      decoration: widget.decoration,
    ),
  );
}

class _MentionQuery {
  const _MentionQuery({
    required this.start,
    required this.end,
    required this.text,
  });

  final int start;
  final int end;
  final String text;
}
