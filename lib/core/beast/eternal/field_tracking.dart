// lib/core/beast/eternal/field_tracking.dart
//
// Phase 2 — Deep Capture: tracked text fields.
//
// Drop-in replacements for TextField / TextFormField that wire the existing
// EternalTracker field methods (fieldFocus / fieldBlur / keystroke) without
// changing the field's behaviour, validation, or appearance.
//
// PRIVACY — what is recorded, and what is never recorded:
//   * focus / blur with the field id only.
//   * keystroke *statistics* only: how many chars were typed, how many
//     backspaces, whether a paste happened (a jump of >1 char), and the
//     timing gaps between edits. The tracker receives counts, never text.
//   * the text itself is NEVER passed to the tracker, NEVER stored in an
//     event payload, and NEVER logged. Passwords, names, questions and
//     comments are all treated the same way.
//   * bulk edits (programmatic set/clear, or a jump of >20 chars at once)
//     are ignored as typing statistics, so e.g. clearing a comment box
//     after submit does not look like 500 backspaces.
//   * all capture is consent-gated inside EternalTracker itself: with no
//     enabled consent scope, or while tracking is paused, these widgets
//     behave exactly like plain fields and record nothing.

import 'package:flutter/material.dart';

import 'eternal_tracker.dart';

/// Shared listener logic for one controller + one field id.
class _FieldStatsListener {
  _FieldStatsListener({
    required TextEditingController? controller,
    required String fieldId,
  })  : _controller = controller,
        _fieldId = fieldId,
        _prevLength = controller?.text.length ?? 0;

  final TextEditingController? _controller;
  final String _fieldId;
  int _prevLength;

  void attach() {
    _controller?.addListener(_onChanged);
  }

  void detach() {
    _controller?.removeListener(_onChanged);
  }

  void _onChanged() {
    final controller = _controller;
    if (controller == null) return;
    final length = controller.text.length;
    final delta = length - _prevLength;
    _prevLength = length;
    if (delta == 0) return;
    // Bulk set/clear/paste of a long block is not typing.
    if (delta.abs() > 20) return;
    if (delta > 0) {
      if (delta > 1) {
        EternalTracker.instance.keystroke(_fieldId, isPaste: true);
      } else {
        EternalTracker.instance.keystroke(_fieldId);
      }
    } else {
      for (var i = 0; i < -delta; i++) {
        EternalTracker.instance.keystroke(_fieldId, isBackspace: true);
      }
    }
  }
}

class _TrackedFieldStateMixin {
  static FocusNode createFocusNode(
    String fieldId,
    void Function(bool hasFocus) onFocusChange,
  ) {
    final node = FocusNode();
    node.addListener(() => onFocusChange(node.hasFocus));
    return node;
  }

  static void handleFocus(String fieldId, bool hasFocus) {
    if (hasFocus) {
      EternalTracker.instance.fieldFocus(fieldId);
    } else {
      EternalTracker.instance.fieldBlur(fieldId);
    }
  }
}

/// Tracked version of [TextField]. See the file header for the privacy rules.
class TrackedTextField extends StatefulWidget {
  const TrackedTextField({
    super.key,
    required this.fieldId,
    this.controller,
    this.decoration,
    this.style,
    this.maxLength,
    this.minLines,
    this.maxLines,
    this.textInputAction,
    this.onSubmitted,
    this.cursorColor,
    this.enabled,
  });

  final String fieldId;
  final TextEditingController? controller;
  final InputDecoration? decoration;
  final TextStyle? style;
  final int? maxLength;
  final int? minLines;
  final int? maxLines;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final Color? cursorColor;
  final bool? enabled;

  @override
  State<TrackedTextField> createState() => _TrackedTextFieldState();
}

class _TrackedTextFieldState extends State<TrackedTextField> {
  late final FocusNode _focusNode;
  late final _FieldStatsListener _stats;

  @override
  void initState() {
    super.initState();
    _focusNode = _TrackedFieldStateMixin.createFocusNode(
      widget.fieldId,
      (hasFocus) =>
          _TrackedFieldStateMixin.handleFocus(widget.fieldId, hasFocus),
    );
    _stats = _FieldStatsListener(
      controller: widget.controller,
      fieldId: widget.fieldId,
    );
    _stats.attach();
  }

  @override
  void dispose() {
    _stats.detach();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: widget.controller,
      focusNode: _focusNode,
      decoration: widget.decoration,
      style: widget.style,
      maxLength: widget.maxLength,
      minLines: widget.minLines,
      maxLines: widget.maxLines,
      textInputAction: widget.textInputAction,
      onSubmitted: widget.onSubmitted,
      cursorColor: widget.cursorColor,
      enabled: widget.enabled,
    );
  }
}

/// Tracked version of [TextFormField]. See the file header for the privacy rules.
class TrackedTextFormField extends StatefulWidget {
  const TrackedTextFormField({
    super.key,
    required this.fieldId,
    this.controller,
    this.decoration,
    this.style,
    this.maxLength,
    this.minLines,
    this.maxLines,
    this.textInputAction,
    this.validator,
    this.enabled,
  });

  final String fieldId;
  final TextEditingController? controller;
  final InputDecoration? decoration;
  final TextStyle? style;
  final int? maxLength;
  final int? minLines;
  final int? maxLines;
  final TextInputAction? textInputAction;
  final FormFieldValidator<String>? validator;
  final bool? enabled;

  @override
  State<TrackedTextFormField> createState() => _TrackedTextFormFieldState();
}

class _TrackedTextFormFieldState extends State<TrackedTextFormField> {
  late final FocusNode _focusNode;
  late final _FieldStatsListener _stats;

  @override
  void initState() {
    super.initState();
    _focusNode = _TrackedFieldStateMixin.createFocusNode(
      widget.fieldId,
      (hasFocus) =>
          _TrackedFieldStateMixin.handleFocus(widget.fieldId, hasFocus),
    );
    _stats = _FieldStatsListener(
      controller: widget.controller,
      fieldId: widget.fieldId,
    );
    _stats.attach();
  }

  @override
  void dispose() {
    _stats.detach();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: widget.controller,
      focusNode: _focusNode,
      decoration: widget.decoration,
      style: widget.style,
      maxLength: widget.maxLength,
      minLines: widget.minLines,
      maxLines: widget.maxLines,
      textInputAction: widget.textInputAction,
      validator: widget.validator,
      enabled: widget.enabled,
    );
  }
}
