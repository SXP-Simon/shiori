import 'package:flutter/widgets.dart';
import 'package:shiori_ui/shiori_ui.dart';

typedef ToastTone = NouveauToastTone;
typedef ToastAction = NouveauToastAction;
typedef ShioriToast = NouveauToast;

/// Application call sites provide the localized message and any action.
void showToast(
  BuildContext context,
  String message, {
  ToastTone tone = ToastTone.info,
  IconData? icon,
  ToastAction? action,
}) =>
    showNouveauToast(context, message, tone: tone, icon: icon, action: action);

void showSuccessToast(
  BuildContext context,
  String message, {
  IconData? icon,
  ToastAction? action,
}) => showToast(
  context,
  message,
  tone: ToastTone.success,
  icon: icon,
  action: action,
);

void showErrorToast(BuildContext context, String message) =>
    showToast(context, message, tone: ToastTone.error);

/// For a user-initiated write that has no result panel of its own. Avoid
/// reporting success until the write completes, or above a newer page.
Future<void> reportAction(
  BuildContext context,
  Future<void> Function() action, {
  required String success,
  required String failure,
  IconData? icon,
  bool Function()? isRelevant,
}) async {
  final route = ModalRoute.of(context);
  var failed = false;
  try {
    await action();
  } catch (_) {
    failed = true;
  }
  if (!context.mounted ||
      route?.isCurrent == false ||
      isRelevant?.call() == false) {
    return;
  }
  if (failed) {
    showErrorToast(context, failure);
  } else {
    showSuccessToast(context, success, icon: icon);
  }
}

void dismissToast(BuildContext context) => dismissNouveauToast(context);
