import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models.dart';
import '../common/app_scope.dart';
import '../tasks/board.dart';
import '../calendar/calendar_items.dart' show DragCard;
import '../common/drag.dart';
import '../common/format.dart';
import '../common/kit.dart';
import '../tasks/task_actions.dart';
import '../tasks/task_detail.dart' show taskStatuses;
import '../common/theme.dart';
import '../common/paper.dart';

/// The bar of a page that uses the whole window. The sidebar opens such a page
/// at once, with nothing to go back to.
PreferredSizeWidget planningBar(
  BuildContext context,
  String first,
  String second, {
  List<Widget> actions = const [],
}) {
  final canPop = ModalRoute.canPopOf(context) ?? false;
  return AppBar(
    toolbarHeight: 52,
    titleSpacing: canPop ? 0 : Screen.side,
    automaticallyImplyLeading: false,
    leading: canPop
        ? QuietIcon(
            LucideIcons.chevronLeft,
            label: 'Back',
            size: 24,
            onPressed: () => Navigator.of(context).maybePop(),
          )
        : null,
    title: TwoTone(first, second, style: context.type.titleLarge),
    actions: [...actions, const SizedBox(width: 10)],
  );
}

/// To do, Doing, Waiting. The status is kept on this device.
class StatusBoardScreen extends StatelessWidget {
  const StatusBoardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final tasks = store.tasks.where((t) => !t.isUncompletable).toList()
      ..sort(store.compareDue);
    return Scaffold(
      appBar: planningBar(context, 'Status', 'board'),
      body: Board(
        columns: [
          for (final s in taskStatuses.entries)
            BoardColumn(
              id: s.key,
              title: s.value,
              tasks: tasks.where((t) => t.status == s.key).toList(),
              onDrop: (id) => store.setLocal(id, {'status': s.key}),
            ),
        ],
      ),
    );
  }
}

/// Four quadrants for the four priorities. A task carried to another one gets
/// its priority.
class MatrixScreen extends StatelessWidget {
  const MatrixScreen({super.key});

  static const _names = {
    1: 'Do first',
    2: 'Plan it',
    3: 'Hand over',
    4: 'Do later',
  };

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final all = store.tasks.where((t) => !t.isUncompletable).toList()
      ..sort(store.compareDue);
    Widget cell(int p) => Expanded(
      child: _Quadrant(
        priority: p,
        advice: _names[p]!,
        tasks: all.where((t) => t.priority == p).toList(),
      ),
    );
    return Scaffold(
      appBar: planningBar(context, 'Priority', 'matrix'),
      body: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: Column(
            children: [
              Expanded(child: Row(children: [cell(1), const Gap(8), cell(2)])),
              const Gap(8),
              Expanded(child: Row(children: [cell(3), const Gap(8), cell(4)])),
            ],
          ),
        ),
      ),
    );
  }
}

class _Quadrant extends StatelessWidget {
  const _Quadrant({
    required this.priority,
    required this.advice,
    required this.tasks,
  });
  final int priority;
  final String advice;
  final List<Task> tasks;

  @override
  Widget build(BuildContext context) {
    final c = context.ink;
    final color = context.priorityColor(priority);
    return DragTarget<Task>(
      onWillAcceptWithDetails: (d) => d.data.priority != priority,
      onAcceptWithDetails: (d) {
        HapticFeedback.lightImpact();
        context.app.store.updateTask(d.data.id, {'priority': priority});
      },
      builder: (context, incoming, _) => LineCard(
        padding: const EdgeInsets.fromLTRB(10, 10, 6, 0),
        color: incoming.isEmpty ? c.surface : c.tint,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Semantics(
                  label: 'Priority $priority',
                  excludeSemantics: true,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: Corners.small,
                    ),
                    child: Text(
                      'P$priority',
                      style: context.type.labelMedium?.copyWith(
                        color: c.surface,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    advice,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.type.titleSmall?.copyWith(color: c.body),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: CountText(tasks.length),
                ),
              ],
            ),
            const Gap(4),
            Expanded(
              child: MouseMoves(
                child: ListView.builder(
                  padding: const EdgeInsets.only(bottom: 12),
                  itemCount: tasks.length,
                  itemBuilder: (context, i) {
                    final t = tasks[i];
                    final late = t.isOverdue(context.store.clock());
                    final row = Semantics(
                      button: true,
                      child: InkWell(
                        onTap: () => TaskActions.open(context, t.id),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 44),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                plain(t.title),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: context.type.bodySmall?.copyWith(
                                  color: c.ink,
                                ),
                              ),
                              if (t.due != null)
                                Text(
                                  context.dueText(t),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.type.labelSmall?.copyWith(
                                    color: late ? c.danger : c.body,
                                    fontWeight: late && Paper.isOn
                                        ? FontWeight.w800
                                        : null,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                    return PickUp<Task>(
                      key: ValueKey(t.id),
                      data: t,
                      feedback: DragCard(t, width: 150, height: 44),
                      childWhenDragging: Opacity(opacity: .3, child: row),
                      child: row,
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
