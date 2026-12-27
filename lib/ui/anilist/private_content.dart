import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/anilist_session.dart';

/// Dialogs, sheets and gallery routes outlive the widgets that opened them.
/// An account change must also remove their contents, including input fields.
Widget aniListPrivateOverlay(AniListSession session, int epoch, Widget child) =>
    ListenableBuilder(
      listenable: session,
      child: child,
      builder: (context, child) => session.epoch == epoch
          ? child!
          : Center(
              heightFactor: 1,
              child: Material(
                type: MaterialType.transparency,
                child: NouveauVineButton(
                  label: context.tr('账号已变更，关闭', 'Account changed. Close'),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ),
            ),
    );
