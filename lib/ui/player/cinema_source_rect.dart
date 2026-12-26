import 'package:flutter/widgets.dart';

/// The controls fill the same box as the video. Match the player's centered
/// BoxFit.contain and convert its logical bounds to FlutterView pixels.
Rect? cinemaSourceRect({
  required Rect bounds,
  required Size video,
  required Size physicalViewSize,
  required double devicePixelRatio,
}) {
  if (!bounds.isFinite ||
      bounds.isEmpty ||
      !video.isFinite ||
      video.shortestSide <= 1 ||
      !physicalViewSize.isFinite ||
      physicalViewSize.isEmpty ||
      !devicePixelRatio.isFinite ||
      devicePixelRatio <= 0) {
    return null;
  }
  final content = Alignment.center.inscribe(
    applyBoxFit(BoxFit.contain, video, bounds.size).destination,
    bounds,
  );
  final logicalView = Offset.zero & (physicalViewSize / devicePixelRatio);
  final visible = content.intersect(logicalView);
  // Clipping one edge would give Android a different aspect from the video.
  final roundingPixel = 1 / devicePixelRatio;
  if (visible.isEmpty ||
      content.width - visible.width > roundingPixel ||
      content.height - visible.height > roundingPixel) {
    return null;
  }
  final rect = Rect.fromLTRB(
    (visible.left * devicePixelRatio).roundToDouble(),
    (visible.top * devicePixelRatio).roundToDouble(),
    (visible.right * devicePixelRatio).roundToDouble(),
    (visible.bottom * devicePixelRatio).roundToDouble(),
  );
  return rect.shortestSide > 1 ? rect : null;
}

({Rect rect, Size viewSize})? cinemaSourceHint(
  BuildContext context,
  Size video,
) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize) return null;
  final origin = MatrixUtils.getAsTranslation(box.getTransformTo(null));
  if (origin == null) return null;
  final view = View.of(context);
  final rect = cinemaSourceRect(
    bounds: origin & box.size,
    video: video,
    physicalViewSize: view.physicalSize,
    devicePixelRatio: view.devicePixelRatio,
  );
  return rect == null ? null : (rect: rect, viewSize: view.physicalSize);
}
