import 'package:flutter/material.dart';

/// Tab can enter a cached row outside the viewport. Reveal the target Flutter
/// chose without adding a tab stop or changing traversal between rows.
Widget directoryBody({required Widget child}) => Focus(
  canRequestFocus: false,
  includeSemantics: false,
  onFocusChange: (focused) {
    if (focused) primaryFocus?.context?.findRenderObject()?.showOnScreen();
  },
  child: SafeArea(top: false, child: child),
);
