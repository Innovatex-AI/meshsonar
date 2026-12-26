// The answer to a press, in view: pages that write their answer under the button (Planner, Trace path).
import 'dart:async' show unawaited;

import 'package:flutter/widgets.dart';

import 'tokens.dart' show Motion;

/// Brings the answer at [key] into view once it is drawn: on a phone it starts under the edge of the sheet or page, so pressing the
/// button seemed to do nothing. One that is in view already stays where it is, and so does one above, unless [above] is set.
void showAnswer(State state, GlobalKey key, {bool above = false}) => WidgetsBinding.instance.addPostFrameCallback((_) {
      final at = key.currentContext;
      if (!state.mounted || at == null) return;
      unawaited(Scrollable.ensureVisible(at,
          duration: Motion.of(state.context, const Duration(milliseconds: 250)),
          curve: Curves.easeOut,
          alignmentPolicy: above ? ScrollPositionAlignmentPolicy.keepVisibleAtStart : ScrollPositionAlignmentPolicy.keepVisibleAtEnd));
    });
