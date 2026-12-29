import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/models.dart';
import '../data/store.dart';
import 'common/pickers.dart';
import 'focus/habits_screen.dart';
import 'focus/planning_screens.dart';
import 'focus/reports_screen.dart';
import 'focus/timeline_screen.dart';
import 'settings/settings_screen.dart';
import 'tasks/filter_screens.dart';
import 'tasks/history_screen.dart';
import 'tasks/project_screen.dart';
import 'tasks/search_screen.dart';

/// A page the sidebar opens at once. [id] names it, such as `project:123`.
typedef SideLink = ({
  String id,
  String name,
  IconData icon,
  Color color,
  int count,
});

abstract final class Places {
  static const search = 'search';
  static const filters = 'filters';
  static const settings = 'settings';

  /// The other pages with everything in them, in the order of Browse.
  static const views = [
    (id: habits, name: 'Habits', icon: LucideIcons.sprout),
    (id: 'status', name: 'Status board', icon: LucideIcons.columns3),
    (id: 'matrix', name: 'Priority matrix', icon: LucideIcons.grid2x2),
    (id: 'timeline', name: 'Timeline', icon: LucideIcons.chartGantt),
    (id: reports, name: 'Reports', icon: LucideIcons.chartNoAxesColumn),
    (id: 'history', name: 'History', icon: LucideIcons.history),
  ];
  static const reports = 'reports';
  static const habits = 'habits';

  static String project(String id) => 'project:$id';
  static String filter(String id) => 'filter:$id';
  static String label(String name) => 'label:$name';

  /// What follows [kind] in [place], or null when it is something else.
  static String? idOf(String kind, String? place) =>
      place != null && place.startsWith('$kind:')
      ? place.substring(kind.length + 1)
      : null;

  static bool exists(AppStore store, String place) {
    final project = idOf('project', place);
    if (project != null) return store.project(project) != null;
    final filter = idOf('filter', place);
    if (filter != null) return filterOf(store, filter) != null;
    final label = idOf('label', place);
    return label == null || store.labels.any((l) => l.name == label);
  }

  static SavedFilter? filterOf(AppStore store, String id) =>
      store.filters.where((f) => f.id == store.resolve(id)).firstOrNull;

  /// Whether both name the same page, also once Todoist gave it another ID.
  static bool same(AppStore store, String? a, String b) {
    if (a == b) return true;
    for (final kind in const ['project', 'filter']) {
      final (x, y) = (idOf(kind, a), idOf(kind, b));
      if (x != null && y != null) return store.resolve(x) == store.resolve(y);
    }
    return false;
  }

  static List<SideLink> favorites(AppStore store) => [
    for (final p in store.projects)
      if (p.isFavorite && !p.isInbox)
        (
          id: project(p.id),
          name: p.name,
          icon: LucideIcons.hash,
          color: projectColor(p),
          count: store.openCount(p.id),
        ),
    for (final f in store.filters)
      if (f.isFavorite)
        (
          id: filter(f.id),
          name: f.name,
          icon: LucideIcons.funnel,
          color: namedColor(f.color),
          count: store.matchCount(f.query),
        ),
    for (final l in store.labels)
      if (l.isFavorite)
        (
          id: label(l.name),
          name: l.name,
          icon: LucideIcons.tag,
          color: namedColor(l.color),
          count: store.labelCount(l.name),
        ),
  ];

  static Widget page(String place) {
    final project = idOf('project', place);
    if (project != null) return ProjectScreen(project);
    final filter = idOf('filter', place);
    if (filter != null) return FilterScreen(filter);
    final label = idOf('label', place);
    if (label != null) return LabelScreen(label);
    return switch (place) {
      search => const SearchScreen(),
      filters => const FiltersScreen(),
      habits => const HabitsScreen(),
      'status' => const StatusBoardScreen(),
      'matrix' => const MatrixScreen(),
      'timeline' => const TimelineScreen(),
      reports => const ReportsScreen(),
      'history' => const HistoryScreen(),
      _ => const SettingsScreen(),
    };
  }
}
