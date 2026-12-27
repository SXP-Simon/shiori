part of 'anilist_models.dart';

/// The complete, unfiltered snapshot of one category. Never build a reorder
/// mutation from the paged, visibility-filtered cards on a profile.
class AniListFavouriteOrder {
  AniListFavouriteOrder({
    required this.viewerId,
    required this.kind,
    required Iterable<({AniListRef item, int? rank})> edges,
  }) : edges = List.unmodifiable(edges);

  final int viewerId;
  final AniListKind kind;
  final List<({AniListRef item, int? rank})> edges;

  bool matches(List<int> ids) {
    if (edges.length != ids.length) return false;
    for (var i = 0; i < edges.length; i++) {
      if (edges[i].item.id != ids[i]) return false;
    }
    return true;
  }

  bool sameSnapshot(AniListFavouriteOrder other) {
    if (kind != other.kind ||
        viewerId != other.viewerId ||
        edges.length != other.edges.length) {
      return false;
    }
    for (var i = 0; i < edges.length; i++) {
      final a = edges[i];
      final b = other.edges[i];
      if (a.item.id != b.item.id || a.rank != b.rank) return false;
    }
    return true;
  }

  /// Keep server-assigned slots, including any gaps. New favorites may have
  /// no individual rank yet, in which case assign a fresh ascending order.
  List<int> get positions {
    final slots = <int>[];
    for (final edge in edges) {
      final rank = edge.rank;
      if (rank == null || (slots.isNotEmpty && rank <= slots.last)) {
        return List.generate(edges.length, (i) => i + 1);
      }
      slots.add(rank);
    }
    return slots;
  }
}
