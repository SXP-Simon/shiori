import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/tracking.dart';
import 'package:shiori/ui/widgets/relation_timeline_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

bool _isPrequel(String relation) {
  final r = relation.toLowerCase();
  return relation.contains('前传') || r.contains('prequel');
}

bool _isSequel(String relation) {
  final r = relation.toLowerCase();
  return relation.contains('续集') || r.contains('sequel');
}

/// Resolves the full ordered prequel/sequel mainline chain around [origin]
/// using bounded BFS over `前传` / `续集` edges.
///
/// Works deterministically regardless of which season the user opened from
/// (e.g., S1, S2, S3, or S4 all yield `[S1, S2, S3, S4]`).
Future<List<BangumiSubject>> resolveBangumiSeriesChain({
  required BangumiSubject origin,
  required List<BangumiSubject> initialRelations,
  required Future<List<BangumiSubject>> Function(int id) fetchRelations,
  required Future<BangumiSubject?> Function(int id) fetchSubject,
  int maxNodes = 20,
}) async {
  final nodes = <int, BangumiSubject>{origin.id: origin};
  final edges = <int, Set<int>>{}; // from (earlier) -> to (later)
  final visited = <int>{origin.id};
  final queue = <int>[];

  void recordEdge(int from, int to) {
    if (from == to) return;
    (edges[from] ??= <int>{}).add(to);
  }

  void ingest(int currentId, List<BangumiSubject> rels) {
    for (final other in rels) {
      if (other.id <= 0 || other.type != origin.type) continue;
      if (other.nsfw || other.locked) continue;
      final pre = _isPrequel(other.relation);
      final seq = _isSequel(other.relation);
      if (!pre && !seq) continue;

      nodes.putIfAbsent(other.id, () => other);
      if (pre) {
        recordEdge(other.id, currentId);
      } else {
        recordEdge(currentId, other.id);
      }
      if (!visited.contains(other.id) && visited.length < maxNodes) {
        visited.add(other.id);
        queue.add(other.id);
      }
    }
  }

  ingest(origin.id, initialRelations);

  // BFS across both prequel and sequel directions with a hard cap.
  while (queue.isNotEmpty) {
    final batch = queue.take(4).toList();
    queue.removeRange(0, batch.length);
    final results = await Future.wait(
      batch.map((id) async {
        try {
          return (id: id, rels: await fetchRelations(id));
        } catch (_) {
          return (id: id, rels: const <BangumiSubject>[]);
        }
      }),
    );
    for (final res in results) {
      ingest(res.id, res.rels);
    }
  }

  // Enrich any node missing date/platform/episodeCount in small batches.
  final needDetail = nodes.values
      .where((s) => s.id != origin.id && (s.date.isEmpty || s.platform.isEmpty))
      .map((s) => s.id)
      .toList();
  for (var i = 0; i < needDetail.length; i += 4) {
    final batch = needDetail.skip(i).take(4).toList();
    final fetched = await Future.wait(
      batch.map((id) async {
        try {
          return await fetchSubject(id);
        } catch (_) {
          return null;
        }
      }),
    );
    for (final s in fetched) {
      if (s != null && s.id > 0) nodes[s.id] = s;
    }
  }

  // Topological sort (Kahn's algorithm), breaking ties chronologically then by ID.
  final inDegree = <int, int>{for (final id in nodes.keys) id: 0};
  for (final targets in edges.values) {
    for (final t in targets) {
      if (inDegree.containsKey(t)) {
        inDegree[t] = (inDegree[t] ?? 0) + 1;
      }
    }
  }

  int compareSubjects(int a, int b) {
    final sa = nodes[a]!;
    final sb = nodes[b]!;
    if (sa.date.isNotEmpty && sb.date.isNotEmpty) {
      final c = sa.date.compareTo(sb.date);
      if (c != 0) return c;
    } else if (sa.year > 0 && sb.year > 0) {
      final c = sa.year.compareTo(sb.year);
      if (c != 0) return c;
    }
    return a.compareTo(b);
  }

  final ready = <int>[
    for (final e in inDegree.entries)
      if (e.value == 0) e.key,
  ]..sort(compareSubjects);

  final ordered = <BangumiSubject>[];
  final placed = <int>{};
  while (ready.isNotEmpty) {
    final id = ready.removeAt(0);
    if (!placed.add(id)) continue;
    ordered.add(nodes[id]!);
    final nexts = edges[id];
    if (nexts != null) {
      for (final next in nexts) {
        if (!inDegree.containsKey(next)) continue;
        final rem = (inDegree[next] ?? 1) - 1;
        inDegree[next] = rem;
        if (rem <= 0 && !placed.contains(next)) {
          ready.add(next);
        }
      }
      ready.sort(compareSubjects);
    }
  }

  // Append any cycle leftovers deterministically by date/ID.
  if (ordered.length < nodes.length) {
    final rest = nodes.keys.where((id) => !placed.contains(id)).toList()
      ..sort(compareSubjects);
    for (final id in rest) {
      ordered.add(nodes[id]!);
    }
  }

  return ordered;
}

/// Progressive series timeline screen for Bangumi multi-season franchises.
/// Shows immediate 1-hop prequel/sequel entries first, then expands to the
/// complete franchise chain with full `year · platform · eps` metadata.
class BgmSeriesTimelineScreen extends StatefulWidget {
  const BgmSeriesTimelineScreen({
    super.key,
    required this.app,
    required this.origin,
    required this.initialRelations,
  });

  final AppController app;
  final BangumiSubject origin;
  final List<BangumiSubject> initialRelations;

  @override
  State<BgmSeriesTimelineScreen> createState() =>
      _BgmSeriesTimelineScreenState();
}

class _BgmSeriesTimelineScreenState extends State<BgmSeriesTimelineScreen> {
  late List<BangumiSubject> _chain;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _chain = _seedChain();
    unawaited(_expand());
  }

  List<BangumiSubject> _seedChain() {
    final prequels = widget.initialRelations
        .where((e) => e.type == widget.origin.type && _isPrequel(e.relation))
        .toList();
    final sequels = widget.initialRelations
        .where((e) => e.type == widget.origin.type && _isSequel(e.relation))
        .toList();
    if (prequels.isNotEmpty || sequels.isNotEmpty) {
      return [...prequels, widget.origin, ...sequels];
    }
    return [
      widget.origin,
      ...widget.initialRelations
          .where((e) => e.type == widget.origin.type)
          .take(12),
    ];
  }

  Future<void> _expand() async {
    try {
      final resolved = await resolveBangumiSeriesChain(
        origin: widget.origin,
        initialRelations: widget.initialRelations,
        fetchRelations: (id) => widget.app.bangumi.client.relations(id),
        fetchSubject: (id) async {
          final mem = widget.app.catalog.memory(id)?.subject;
          if (mem != null && mem.date.isNotEmpty && mem.platform.isNotEmpty) {
            return mem;
          }
          final cached = (await widget.app.catalog.cached(id))?.subject;
          if (cached != null &&
              cached.date.isNotEmpty &&
              cached.platform.isNotEmpty) {
            return cached;
          }
          return widget.app.bangumi.client.subject(id);
        },
      );
      if (mounted && resolved.isNotEmpty) {
        setState(() {
          _chain = resolved;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final seriesRoot = _chain.isNotEmpty
        ? bgmTitle(app, _chain.first)
        : bgmTitle(app, widget.origin);

    String metaOf(BangumiSubject s) => [
      if (s.year > 0) '${s.year}',
      if (s.platform.isNotEmpty) s.platform else bgmType(context, s.type),
      if (s.episodeCount > 0 && s.type == 2)
        context.tr('${s.episodeCount} 话', '${s.episodeCount} eps'),
    ].join(' · ');

    final nodes = <NouveauRelationTimelineNode>[
      for (var i = 0; i < _chain.length; i++)
        () {
          final entrySubject = _chain[i];
          final isCurrent = entrySubject.id == widget.origin.id;
          final tracked = app.bangumi.entry(entrySubject.id);
          final statusLabel = isCurrent
              ? context.tr('当前', 'Current')
              : tracked != null
              ? bangumiStatusLabel(
                  context,
                  tracked.status,
                  type: entrySubject.type,
                )
              : '';
          return NouveauRelationTimelineNode(
            label: context.tr('第 ${i + 1} 部', 'Part ${i + 1}'),
            statusLabel: statusLabel,
            title: bgmTitle(app, entrySubject),
            meta: metaOf(entrySubject),
            posterUrl: entrySubject.coverUrl.isNotEmpty
                ? bangumiCoverAt(entrySubject.coverUrl, 240)
                : '',
            isCurrent: isCurrent,
            hasProgress: tracked != null,
            onTap: isCurrent
                ? null
                : () => openBgmSubject(context, app, entrySubject),
          );
        }(),
    ];

    return RelationTimelineScreen(
      seriesTitle: seriesRoot,
      subtitle: _loading
          ? context.tr(
              '主线 ${_chain.length} 部 · 正在补全系列…',
              '${_chain.length} entries · loading full series…',
            )
          : context.tr('主线 ${_chain.length} 部', '${_chain.length} entries'),
      nodes: nodes,
    );
  }
}
