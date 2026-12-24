import 'choices.dart';
import 'models.dart';

/// What the rules for putting episodes away need to know.
class ArchiveRules {
  const ArchiveRules({
    required this.played,
    required this.inactive,
    this.limit = 0,
    this.starredToo = false,
  });
  final AfterPlayed played;
  final Inactive inactive;
  final int limit;
  final bool starredToo;

  /// Those of a show's episodes that can go. [busy] ones stay: what plays and
  /// what waits in line.
  List<Episode> outdated(
    List<Episode> newestFirst,
    EpisodeState Function(String) state,
    bool Function(String) busy,
    DateTime now,
  ) {
    final out = <Episode>[];
    var kept = 0;
    for (final e in newestFirst) {
      final s = state(e.id);
      if (s.archived || busy(e.id) || s.starred && !starredToo) continue;
      bool passed(Duration wait, DateTime? since) =>
          since == null || !now.isBefore(since.add(wait));
      if (played.wait case final wait?
          when s.played && passed(wait, s.heardAt)) {
        out.add(e);
        continue;
      }
      if (inactive.wait case final wait?
          when !s.played &&
              [
                e.published,
                s.heardAt,
                s.touchedAt,
              ].every((t) => passed(wait, t))) {
        out.add(e);
        continue;
      }
      // Whatever was taken back out by hand stays out.
      if (limit > 0 && ++kept > limit && s.touchedAt == null) out.add(e);
    }
    return out;
  }
}
