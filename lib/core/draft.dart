import 'quick_add.dart';

/// A task that was still being written when its sheet was closed.
class Draft {
  Draft({
    required this.text,
    this.note = '',
    this.opened,
    this.day,
    this.timed = false,
    this.minutes,
    this.projectId,
    this.sectionId,
    PlainWords? plain,
    Set<String>? inserted,
  }) : plain = plain ?? PlainWords(),
       inserted = inserted ?? {};

  final String text;
  final String note;

  /// What the sheet was opened with. Day and place are only taken over by a
  /// sheet opened the same way; elsewhere the new task belongs there.
  final Object? opened;
  final DateTime? day;
  final bool timed;
  final int? minutes;
  final String? projectId;
  final String? sectionId;
  final PlainWords plain;
  final Set<String> inserted;

  bool sameAs(Draft other) =>
      text.trim() == other.text.trim() &&
      note.trim() == other.note.trim() &&
      day == other.day &&
      timed == other.timed &&
      projectId == other.projectId &&
      sectionId == other.sectionId;
}

/// Holds the last unsaved task for a moment, so a tap beside the sheet loses
/// nothing. Closing it a second time right away throws it away.
class DraftBuffer {
  DraftBuffer(this._clock);
  static const keeps = Duration(seconds: 15);

  final DateTime Function() _clock;
  Draft? _draft;
  DateTime? _since;

  bool _fresh(DateTime? since) =>
      since != null && _clock().difference(since) <= keeps;

  /// The draft for a new sheet, if there is one. It is no longer held then.
  Draft? take() {
    final draft = _fresh(_since) ? _draft : null;
    _draft = null;
    _since = draft == null ? null : _clock();
    return draft;
  }

  /// A sheet closes with [draft] unsaved. [taken] is what [take] gave it.
  void keep(Draft draft, {Draft? taken}) {
    final again = taken != null && draft.sameAs(taken) && _fresh(_since);
    _draft = again ? null : draft;
    _since = again ? null : _clock();
  }

  void clear() => _draft = _since = null;
}
