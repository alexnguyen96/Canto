import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/day_layout.dart' show weekStartOf;
import '../../core/models.dart';
import '../../core/timeline.dart';
import '../../integrations/calendar_bridge.dart';
import '../calendar/calendar_items.dart';
import '../calendar/calendar_view.dart' show TodayTile;
import '../calendar/event_sheet.dart';
import '../common/app_scope.dart';
import '../common/drag.dart';
import '../common/format.dart';
import '../common/kit.dart';
import '../common/paper.dart';
import '../common/pickers.dart';
import '../common/theme.dart';
import '../tasks/project_screen.dart';
import '../tasks/quick_add.dart';
import '../tasks/task_actions.dart';
import 'planning_screens.dart' show planningBar;

enum _Kind { task, event, done }

/// What a bar stands for.
class _Entry {
  const _Entry(this.kind, this.color, {this.task, this.event, this.tasks});
  final _Kind kind;
  final Color color;
  final Task? task;
  final CalendarEvent? event;

  /// Several tasks finished on one day share a bar.
  final List<Task>? tasks;
  String get id =>
      '${kind.name}/${task?.id ?? tasks?.first.id ?? event!.key ?? event!.id}'
      '/${event?.start}';
}

/// A project or a calendar with its bars.
class _Group {
  _Group(this.title, this.icon, this.color, {this.onTap});
  final String title;
  final IconData icon;
  final Color color;
  final VoidCallback? onTap;
  final raw = <TimelineBar<_Entry>>[];
  late final bars = packBars(raw);
  late final lanes = lanesOf(bars);
}

/// Tasks from their date to their deadline, and events, as bars over the days.
/// Every project and calendar has its own band.
class TimelineScreen extends StatefulWidget {
  const TimelineScreen({super.key});
  @override
  State<TimelineScreen> createState() => _TimelineScreenState();
}

class _TimelineScreenState extends State<TimelineScreen> {
  static const _weeksBefore = 6;
  static const _weeks = 40;
  static const _days = _weeks * 7;
  static const _lane = 44.0;

  /// Space above and below the bars of a band, and between two bands.
  static const _pad = 6.0;
  static const _gap = 14.0;
  static const _header = 48.0;

  ScrollController? _x;
  late DateTime _first;
  double _dayWidth = 48;

  /// The first visible week, so only the bars around it are built.
  final _week = ValueNotifier(0);

  /// The bar being moved and by how many days.
  final _held = ValueNotifier<(String, int)?>(null);

  /// The day a task from the tray is held over.
  final _over = ValueNotifier<int?>(null);
  final _field = GlobalKey();
  bool _tray = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = context.store;
    _first = addDays(
      weekStartOf(store.today, store.weekStart),
      -_weeksBefore * 7,
    );
    _dayWidth = store.setting<num>('timeline_day')?.toDouble() ?? 48;
    _x ??= ScrollController(initialScrollOffset: _todayOffset)
      ..addListener(_scrolled);
    _scrolled();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.app.calendars.ensure(_first, addDays(_first, _days));
      }
    });
  }

  @override
  void dispose() {
    _x?.dispose();
    _week.dispose();
    _held.dispose();
    _over.dispose();
    super.dispose();
  }

  int get _today => daysBetween(_first, context.app.store.today);

  /// Today with two days before it.
  double get _todayOffset => (_today - 2) * _dayWidth;

  void _scrolled() {
    final x = _x!;
    final offset = x.hasClients ? x.offset : x.initialScrollOffset;
    _week.value = (offset / _dayWidth / 7).floor().clamp(0, _weeks);
  }

  void _goToday() {
    final x = _x!;
    final to = _todayOffset.clamp(0.0, x.position.maxScrollExtent);
    final time = Motion.of(context, Motion.move);
    time == Duration.zero
        ? x.jumpTo(to)
        : go(x.animateTo(to, duration: time, curve: Motion.curve));
  }

  void _setWidth(double width) {
    final x = _x!;
    final day = x.offset / _dayWidth;
    context.app.store.setSetting('timeline_day', width);
    // The new width is only laid out in the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) x.jumpTo(min(day * width, x.position.maxScrollExtent));
    });
  }

  // ---------------------------------------------------------------- content

  /// How many days a title of this length takes beside a bar.
  int _beside(String title, int days, {bool leading = false}) {
    final width = min(title.length * 6.8, 180) + (leading ? 20 : 0) + 14;
    final bar = days * _dayWidth - 4;
    // A long bar cuts its title instead.
    if (width <= bar || bar >= 120) return 0;
    return ((width + 4) / _dayWidth).ceil();
  }

  void _put(
    _Group group,
    _Entry entry,
    String title,
    DateTime start,
    DateTime end,
  ) {
    final from = daysBetween(_first, start);
    final to = max(from, daysBetween(_first, end));
    if (to < 0 || from >= _days) return;
    group.raw.add(
      TimelineBar(
        entry,
        max(0, from),
        min(to, _days - 1),
        title: title,
        beside: _beside(
          title,
          to - from + 1,
          leading: entry.kind == _Kind.done,
        ),
      ),
    );
  }

  List<_Group> _groups() {
    final app = context.app;
    final store = app.store;
    final projects = <String, _Group>{
      for (final p in [
        ?store.project(store.inboxId),
        for (final row in store.projectTree)
          if (!row.project.isInbox) row.project,
      ])
        p.id: _Group(
          p.isInbox ? 'Inbox' : p.name,
          p.isInbox ? LucideIcons.inbox : LucideIcons.hash,
          projectColor(p),
          onTap: () => push(context, ProjectScreen(p.id)),
        ),
    };
    _Group? groupOf(Task t) =>
        projects[store.project(t.projectId)?.id ?? store.inboxId];
    for (final t in store.tasks) {
      final start = t.due?.day ?? t.deadline;
      final group = groupOf(t);
      if (start == null || group == null) continue;
      final length = t.end?.subtract(const Duration(seconds: 1));
      final end = [
        start,
        ?t.deadline,
        if (length != null) dateOnly(length),
      ].reduce((a, b) => a.isAfter(b) ? a : b);
      _put(
        group,
        _Entry(_Kind.task, group.color, task: t),
        plain(t.title),
        start,
        end,
      );
    }
    if (store.setting<bool>('timeline_done') != false) {
      final oneDay = <(_Group, DateTime), List<Task>>{};
      for (final t in store.recentlyCompleted) {
        final day = t.completedAt == null ? null : dateOnly(t.completedAt!);
        final group = groupOf(t);
        if (day == null || group == null) continue;
        final due = t.due?.day;
        // From the day it was planned for, if it was finished later.
        if (due == null || !due.isBefore(day)) {
          (oneDay[(group, day)] ??= []).add(t);
          continue;
        }
        _put(
          group,
          _Entry(_Kind.done, group.color, task: t),
          plain(t.title),
          due,
          day,
        );
      }
      for (final MapEntry(key: (group, day), value: tasks) in oneDay.entries) {
        _put(
          group,
          tasks.length == 1
              ? _Entry(_Kind.done, group.color, task: tasks.single)
              : _Entry(_Kind.done, group.color, tasks: tasks),
          tasks.length == 1 ? plain(tasks.single.title) : '${tasks.length}',
          day,
          day,
        );
      }
    }

    final calendars = <String, _Group>{};
    if (store.setting<bool>('timeline_events') != false) {
      final hub = app.calendars;
      final seen = <String>{};
      for (var i = 0; i < _days; i++) {
        for (final e in hub.eventsOn(addDays(_first, i))) {
          final color = shade(e.color);
          final entry = _Entry(_Kind.event, color, event: e);
          if (!seen.add(entry.id)) continue;
          final name = hub.nameOf(e);
          final group = calendars[name] ??= _Group(
            name.isEmpty ? 'Events' : name,
            LucideIcons.calendar,
            color,
          );
          _put(group, entry, e.title, dateOnly(e.start), e.days.last);
        }
      }
    }
    return [
      for (final group in projects.values)
        if (group.raw.isNotEmpty) group,
      for (final group in calendars.values)
        if (group.raw.isNotEmpty) group,
    ];
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final hub = context.app.calendars;
    return ListenableBuilder(
      listenable: hub,
      builder: (context, _) {
        final groups = _groups();
        return Scaffold(
          appBar: planningBar(
            context,
            'Your',
            'timeline',
            actions: [
              TodayTile(day: store.today, active: false, onTap: _goToday),
              QuietIcon(
                LucideIcons.panelBottom,
                label: _tray ? 'Hide unscheduled' : 'Show unscheduled',
                selected: _tray,
                onPressed: () => setState(() => _tray = !_tray),
              ),
              QuietIcon(
                LucideIcons.slidersHorizontal,
                label: 'Timeline options',
                onPressed: _options,
              ),
            ],
          ),
          body: Column(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) => _timeline(groups, box.maxWidth),
                ),
              ),
              if (_tray)
                UnscheduledTray(
                  tasks: CalendarItems(store, hub).unscheduled,
                  onAdd: () => showQuickAdd(context),
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _options() {
    final store = context.app.store;
    final events = store.setting<bool>('timeline_events') != false;
    final done = store.setting<bool>('timeline_done') != false;
    return showActions(context, 'Timeline', [
      for (final (label, width) in const [
        ('Narrow days', 32.0),
        ('Regular days', 48.0),
        ('Wide days', 84.0),
      ])
        SheetAction(
          label,
          LucideIcons.moveHorizontal,
          () => _setWidth(width),
          selected: _dayWidth == width,
        ),
      SheetAction(
        'Show events',
        LucideIcons.calendar,
        () => store.setSetting('timeline_events', !events),
        selected: events,
      ),
      SheetAction(
        'Show completed tasks',
        LucideIcons.circleCheck,
        () => store.setSetting('timeline_done', !done),
        selected: done,
      ),
    ]);
  }

  Widget _timeline(List<_Group> groups, double width) {
    final c = context.ink;
    // On a phone the names stand above the bars instead of beside them.
    final side = width >= 600 ? 168.0 : 0.0;
    final x = _x!;
    final shown = (width / _dayWidth).ceil();
    return Stack(
      children: [
        Sideways(
          controller: x,
          child: SingleChildScrollView(
            controller: x,
            scrollDirection: Axis.horizontal,
            physics: const ClampingScrollPhysics(),
            child: SizedBox(
              width: max(width, side + _days * _dayWidth),
              child: DragTarget<Task>(
                onMove: (d) => _over.value = _dayAt(d, side),
                onLeave: (_) => _over.value = null,
                onAcceptWithDetails: (d) {
                  final day = _dayAt(d, side);
                  _over.value = null;
                  if (day == null) return;
                  HapticFeedback.lightImpact();
                  context.app.store.reschedule(d.data.id, addDays(_first, day));
                },
                builder: (context, _, _) => CustomPaint(
                  key: _field,
                  painter: _Days(
                    width: _dayWidth,
                    side: side,
                    top: _header,
                    days: _days,
                    first: _first,
                    today: _today,
                    ink: c.ink,
                    line: c.line,
                    accent: c.accent,
                    over: _over,
                    scroll: x,
                  ),
                  child: ValueListenableBuilder(
                    valueListenable: _week,
                    builder: (context, week, _) {
                      final from = week * 7 - 7;
                      final to = week * 7 + shown + 14;
                      return Column(
                        children: [
                          SizedBox(
                            height: _header,
                            child: _head(side, max(0, from), min(to, _days)),
                          ),
                          Expanded(
                            child: ListView.builder(
                              padding: const EdgeInsets.only(
                                top: _gap,
                                bottom: 60,
                              ),
                              itemCount: groups.length,
                              itemBuilder: (context, i) =>
                                  _band(groups[i], side, from, to),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
        if (groups.isEmpty)
          Positioned.fill(
            top: _header,
            left: side,
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: Screen.side),
                child: EmptyState(
                  first: 'Nothing',
                  second: 'scheduled',
                  body:
                      'Tasks with a date or a deadline and the events of your '
                      'calendars appear here.',
                  action: 'Add a task for today',
                  onAction: () =>
                      showQuickAdd(context, day: context.app.store.today),
                ),
              ),
            ),
          ),
      ],
    );
  }

  int? _dayAt(DragTargetDetails<Task> d, double side) {
    final box = _field.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return null;
    // The card hangs from where it was taken; its left edge marks the day.
    final day = (box.globalToLocal(d.offset).dx + 12 - side) ~/ _dayWidth;
    return day < 0 || day >= _days ? null : day;
  }

  /// Keeps [child] at the left while the days move below it.
  Widget _pinned({required Widget child}) => AnimatedBuilder(
    animation: _x!,
    builder: (context, child) => Transform.translate(
      offset: Offset(_x!.hasClients ? max(0, _x!.offset) : 0, 0),
      child: child,
    ),
    child: child,
  );

  // ----------------------------------------------------------------- header

  TextStyle? get _small => context.type.labelSmall?.copyWith(fontSize: 10);

  /// The name of a month at its first day, or the number of a week.
  Widget? _marker(int i, double side, int weekStart) {
    final day = addDays(_first, i);
    final isMonth = day.day == 1;
    // The name of a month takes the room of the next days.
    if (!isMonth && (day.weekday % 7 != weekStart % 7 || day.day < 4)) {
      return null;
    }
    return Positioned(
      left: side + i * _dayWidth + 6,
      top: 3,
      child: Text(
        isMonth
            ? monthNames[day.month - 1].toUpperCase()
            : '${weekNumber(day)}',
        semanticsLabel: isMonth ? null : 'Week ${weekNumber(day)}',
        style: isMonth
            ? _small?.copyWith(
                color: context.ink.accent,
                fontWeight: FontWeight.w700,
              )
            : _small,
      ),
    );
  }

  Widget _head(double side, int from, int to) {
    final c = context.ink;
    final small = _small;
    final weekStart = context.app.store.weekStart;
    return MediaQuery.withNoTextScaling(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var i = from; i < to; i++) ...[
            () {
              final day = addDays(_first, i);
              final today = i == _today;
              final weekend = day.weekday > 5;
              return Positioned(
                left: side + i * _dayWidth,
                width: _dayWidth,
                bottom: 4,
                height: 24,
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 1),
                  alignment: Alignment.center,
                  decoration: today
                      ? BoxDecoration(
                          color: Paper.isOn
                              ? c.ink
                              : c.accent.withValues(alpha: .22),
                          borderRadius: Corners.small,
                        )
                      : null,
                  child: Text(
                    _dayWidth < 40
                        ? '${day.day}'
                        : '${weekdayShort(day)[0]} ${day.day}',
                    semanticsLabel: fullDay(day),
                    style: context.type.labelMedium?.copyWith(
                      color: today
                          ? (Paper.isOn ? c.onInk : c.ink)
                          : weekend
                          ? c.faint
                          : c.ink,
                      fontWeight: today ? FontWeight.w700 : null,
                    ),
                  ),
                ),
              );
            }(),
            ?_marker(i, side, weekStart),
          ],
          // The month at the left edge, over what scrolls below it.
          Positioned(
            left: 0,
            top: 0,
            height: side > 0 ? _header - 1 : 19,
            child: _pinned(
              child: AnimatedBuilder(
                animation: _x!,
                builder: (context, _) {
                  final offset = _x!.hasClients
                      ? _x!.offset
                      : _x!.initialScrollOffset;
                  final day = addDays(_first, max(0, offset) ~/ _dayWidth);
                  return Container(
                    width: side > 0 ? side : null,
                    color: c.canvas,
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.only(left: 14, right: 10),
                    child: Text(
                      side > 0
                          ? '${monthNames[day.month - 1]} ${day.year}'
                          : monthNames[day.month - 1].toUpperCase(),
                      style: side > 0
                          ? context.type.titleSmall
                          : small?.copyWith(
                              color: c.accent,
                              fontWeight: FontWeight.w700,
                            ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------ bands

  Widget _band(_Group group, double side, int from, int to) {
    final c = context.ink;
    final title = side > 0 ? 0.0 : 34.0;
    final height = title + group.lanes * _lane + 2 * _pad;
    return Padding(
      padding: const EdgeInsets.only(bottom: _gap),
      child: SizedBox(
        height: height,
        child: Stack(
          children: [
            Positioned.fill(
              child: ColoredBox(
                color: c.ink.withValues(alpha: Paper.isOn ? 0 : .035),
              ),
            ),
            for (final bar in group.bars)
              if (bar.last >= from && bar.from <= to)
                Positioned(
                  key: ValueKey(bar.item.id),
                  left: side + bar.from * _dayWidth + 2,
                  top: title + _pad + bar.lane * _lane + 2,
                  height: _lane - 4,
                  child: _bar(bar),
                ),
            Positioned(
              left: 0,
              top: 0,
              height: side > 0 ? height : title,
              child: _pinned(child: _name(group, side)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _name(_Group group, double side) {
    final c = context.ink;
    final row = Row(
      mainAxisSize: side > 0 ? MainAxisSize.max : MainAxisSize.min,
      children: [
        Icon(group.icon, size: 14, color: group.color),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            group.title,
            maxLines: side > 0 ? 2 : 1,
            overflow: TextOverflow.ellipsis,
            textScaler: MediaQuery.textScalerOf(context)
                .clamp(maxScaleFactor: 1.3),
            style: context.type.labelMedium?.copyWith(color: c.ink),
          ),
        ),
      ],
    );
    return Semantics(
      header: true,
      child: Material(
        color: side > 0
            ? Color.alphaBlend(
                c.accent.withValues(alpha: Paper.isOn ? 0 : .06),
                c.surface,
              )
            : Colors.transparent,
        child: InkWell(
          onTap: group.onTap,
          child: Container(
            width: side > 0 ? side : null,
            constraints: const BoxConstraints(maxWidth: 260),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: side > 0
                ? BoxDecoration(
                    border: Border(right: BorderSide(color: c.line)),
                  )
                : null,
            alignment: Alignment.centerLeft,
            child: row,
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------------- bars

  bool _canMove(_Entry e) => e.kind == _Kind.task;

  void _start(_Entry e) {
    HapticFeedback.mediumImpact();
    _held.value = (e.id, 0);
  }

  void _shift(_Entry e, double dx) {
    final days = (dx / _dayWidth).round();
    if (_held.value == (e.id, days)) return;
    HapticFeedback.selectionClick();
    _held.value = (e.id, days);
  }

  void _drop(_Entry e) {
    final days = _held.value?.$2 ?? 0;
    _held.value = null;
    if (days == 0) return;
    final store = context.app.store;
    final t = store.task(e.task!.id);
    if (t == null) return;
    final due = t.due?.day;
    if (due == null) {
      store.updateTask(t.id, {'deadline': addDays(t.deadline!, days)});
    } else {
      store.reschedule(t.id, addDays(due, days));
    }
  }

  Widget _bar(TimelineBar<_Entry> bar) {
    final c = context.ink;
    final e = bar.item;
    final width = bar.days * _dayWidth - 4;
    final done = e.kind == _Kind.done;
    final event = e.kind == _Kind.event;
    final late =
        e.kind == _Kind.task && e.task!.isOverdue(context.app.store.clock());
    final fill = done
        ? c.surface
        : event
        ? eventFill(context, e.color)
        : e.color;
    final style = context.type.labelMedium?.copyWith(
      color: done
          ? c.body
          : event
          ? c.ink
          : textOn(fill),
    );
    Widget text(TextStyle? style) => Text(
      bar.title,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
      style: style,
    );
    final box = Container(
      width: width,
      padding: EdgeInsets.only(left: event ? 7 : 8, right: 6),
      alignment: Alignment.centerLeft,
      decoration: ShapeDecoration(
        color: fill,
        shape: RoundedRectangleBorder(
          borderRadius: Corners.small,
          side: done || Paper.isOn
              ? BorderSide(color: done ? c.line : e.color)
              : BorderSide.none,
        ),
      ),
      child: Row(
        children: [
          if (done) ...[
            Icon(LucideIcons.check, size: 13, color: e.color),
            const SizedBox(width: 5),
          ],
          if (event) ...[
            // Tells an event from a task, as in the calendar.
            Container(width: barWidth, height: 20, color: e.color),
            const SizedBox(width: 6),
          ],
          if (bar.beside == 0) Expanded(child: text(style)),
        ],
      ),
    );
    final content = Row(
      children: [
        box,
        if (bar.beside > 0)
          Container(
            constraints: const BoxConstraints(maxWidth: 200),
            padding: const EdgeInsets.only(left: 6),
            child: text(
              context.type.labelMedium?.copyWith(
                color: late
                    ? c.danger
                    : done
                    ? c.body
                    : c.ink,
              ),
            ),
          ),
      ],
    );
    final start = addDays(_first, bar.from);
    final end = addDays(_first, bar.to);
    final what = switch (e.kind) {
      _Kind.task => '',
      _Kind.event => 'Event, ',
      _Kind.done when e.tasks != null => 'Completed tasks, ',
      _Kind.done => 'Completed, ',
    };
    final gestures = Semantics(
      button: !done || e.tasks != null,
      label:
          '$what${bar.title}, ${shortDate(start)}'
          '${end == start ? '' : ' to ${shortDate(end)}'}',
      excludeSemantics: true,
      child: GestureDetector(
        supportedDevices: const {PointerDeviceKind.mouse},
        onHorizontalDragStart: _canMove(e) ? (_) => _start(e) : null,
        onHorizontalDragUpdate: _canMove(e)
            ? (d) => _shift(e, _pull += d.delta.dx)
            : null,
        onHorizontalDragEnd: _canMove(e) ? (_) => _letGo(e) : null,
        onHorizontalDragCancel: _canMove(e) ? _cancel : null,
        child: GestureDetector(
          supportedDevices: fingers,
          onLongPressStart: _canMove(e) ? (_) => _start(e) : null,
          onLongPressMoveUpdate: (d) => _shift(e, d.offsetFromOrigin.dx),
          onLongPressEnd: _canMove(e) ? (_) => _drop(e) : null,
          onLongPressCancel: _canMove(e) ? _cancel : null,
          child: GestureDetector(
            onTap: switch (e.kind) {
              _Kind.task => () => TaskActions.open(context, e.task!.id),
              _Kind.event => () => showEvent(context, e.event!),
              _Kind.done when e.tasks != null => () => showActions(
                context,
                'Completed ${friendlyDay(start, context.app.store.today)}',
                [
                  for (final t in e.tasks!)
                    SheetAction(plain(t.title), LucideIcons.circleCheck, null),
                ],
              ),
              _Kind.done => null,
            },
            child: content,
          ),
        ),
      ),
    );
    return Tooltip(
      message: e.tasks?.map((t) => plain(t.title)).join('\n') ?? bar.title,
      waitDuration: const Duration(milliseconds: 600),
      excludeFromSemantics: true,
      // A finger holds a bar to move it.
      triggerMode: TooltipTriggerMode.manual,
      child: ValueListenableBuilder(
        valueListenable: _held,
        builder: (context, held, child) {
          final mine = held?.$1 == e.id;
          return Transform.translate(
            offset: Offset(mine ? held!.$2 * _dayWidth : 0, 0),
            child: Opacity(
              opacity: held == null || mine ? 1 : .55,
              child: child,
            ),
          );
        },
        child: gestures,
      ),
    );
  }

  double _pull = 0;

  void _letGo(_Entry e) {
    _pull = 0;
    _drop(e);
  }

  void _cancel() {
    _pull = 0;
    _held.value = null;
  }
}

/// Lines between the days, with weekends and today shaded.
class _Days extends CustomPainter {
  _Days({
    required this.width,
    required this.side,
    required this.top,
    required this.days,
    required this.first,
    required this.today,
    required this.ink,
    required this.line,
    required this.accent,
    required this.over,
    required this.scroll,
  }) : super(repaint: Listenable.merge([over, scroll]));
  final double width;
  final double side;
  final double top;
  final int days;
  final DateTime first;
  final int today;
  final Color ink;
  final Color line;
  final Color accent;
  final ValueNotifier<int?> over;
  final ScrollController scroll;

  @override
  void paint(Canvas canvas, Size size) {
    final height = size.height - top;
    canvas.drawRect(
      Rect.fromLTWH(0, top - 1, size.width, 1),
      Paint()..color = line,
    );
    // The names at the left cover the days that scroll below them.
    final left = scroll.hasClients ? max(0.0, scroll.offset) : 0.0;
    canvas.clipRect(Rect.fromLTRB(left + side, 0, size.width, size.height));
    Rect column(int day) =>
        Rect.fromLTWH(side + day * width, top, width, height);
    final shadeOf = Paint()..color = ink.withValues(alpha: .05);
    final pen = Paint()..color = line.withValues(alpha: .6);
    for (var i = 0; i < days; i++) {
      final weekday = (first.weekday - 1 + i) % 7;
      if (weekday > 4 && !Paper.isOn) canvas.drawRect(column(i), shadeOf);
      canvas.drawRect(Rect.fromLTWH(side + i * width, top, 1, height), pen);
    }
    canvas.drawRect(
      column(today),
      Paint()..color = accent.withValues(alpha: .12),
    );
    if (over.value case final day?) {
      canvas.drawRect(
        column(day),
        Paint()..color = accent.withValues(alpha: .28),
      );
    }
  }

  @override
  bool shouldRepaint(_Days old) =>
      old.width != width ||
      old.side != side ||
      old.today != today ||
      old.first != first ||
      old.ink != ink ||
      old.line != line ||
      old.accent != accent;
}
