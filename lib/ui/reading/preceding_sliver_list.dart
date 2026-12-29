import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// The rows before a centered scroll view's anchor, in reading order.
///
/// Use [SliverPaintOrder.lastIsTop] for the non-overlapping slivers so the
/// viewport visits this list before the one starting at the anchor.
class PrecedingSliverList extends SliverList {
  PrecedingSliverList({
    super.key,
    required int itemCount,
    required IndexedWidgetBuilder itemBuilder,
  }) : super(
         delegate: SliverChildBuilderDelegate(
           (context, i) => itemBuilder(context, itemCount - 1 - i),
           semanticIndexCallback: (_, i) => itemCount - 1 - i,
           childCount: itemCount,
         ),
       );

  @override
  RenderSliverList createRenderObject(BuildContext context) =>
      _RenderPrecedingList(
        childManager: context as SliverMultiBoxAdaptorElement,
      );
}

class _RenderPrecedingList extends RenderSliverList {
  _RenderPrecedingList({required super.childManager});

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    // Scrollable uses the first non-hidden index. These rows grow upwards.
    for (var row = lastChild; row != null; row = childBefore(row)) {
      visitor(row);
    }
  }
}
