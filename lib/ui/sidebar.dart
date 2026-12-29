import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../data/store.dart';
import 'common/app_scope.dart';
import 'common/drag.dart';
import 'common/kit.dart';
import 'common/paper.dart';
import 'common/pickers.dart';
import 'common/theme.dart';
import 'places.dart';
import 'tasks/filter_screens.dart';
import 'tasks/project_list.dart';
import 'tasks/project_screen.dart';

/// The column beside the pages of a wide window: the tabs and all that a phone
/// has under Browse. Folded it only shows the icons.
class Sidebar extends StatelessWidget {
  const Sidebar({
    super.key,
    required this.tab,
    required this.place,
    required this.onTab,
    required this.onPlace,
    required this.onAdd,
  });

  /// The open tab, or null while [place] is open.
  final int? tab;
  final String? place;
  final ValueChanged<int> onTab;
  final ValueChanged<String> onPlace;
  final VoidCallback onAdd;

  static const _hidden = 'side_hidden';
  static const _views = 'side_views';
  static const _favorites = 'side_favorites';
  static const _projects = 'side_projects';

  static double widthOf(BuildContext context) =>
      context.store.setting<bool>(_hidden) == true
      ? 60
      : MediaQuery.sizeOf(context).width >= 1000
      ? 264
      : 224;

  static void toggle(AppStore store) =>
      store.setSetting(_hidden, store.setting<bool>(_hidden) != true);

  @override
  Widget build(BuildContext context) {
    final c = context.ink;
    final store = context.store;
    final slim = store.setting<bool>(_hidden) == true;
    final late = store.overdueTasks.length;
    final showViews = store.setting<bool>(_views) != false;

    Widget row(
      IconData icon,
      String label, {
      required bool selected,
      required VoidCallback onTap,
      int count = 0,
    }) => SideRow(
      icon: icon,
      label: label,
      count: count,
      slim: slim,
      selected: selected,
      onTap: onTap,
    );
    Widget tabRow(int i, IconData icon, String label, {int count = 0}) => row(
      icon,
      label,
      count: count,
      selected: tab == i,
      onTap: () => onTab(i),
    );
    Widget placeRow(String id, IconData icon, String label, {int count = 0}) =>
        row(
          icon,
          label,
          count: count,
          selected: _isOpen(store, id),
          onTap: () => onPlace(id),
        );

    return DecoratedBox(
      decoration: BoxDecoration(
        // One step away from the page, in both themes.
        color: Paper.isOn || context.isDark ? c.surface : c.tint,
        border: Paper.isOn || context.isDark
            ? Border(right: BorderSide(color: c.line))
            : null,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
          right: false,
          bottom: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 10, 8, 6),
                child: slim ? _toggle(store, slim) : _head(context, store),
              ),
              Expanded(
                child: MouseMoves(
                  child: CustomScrollView(
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        sliver: SliverList.list(
                          children: [
                            SideRow(
                              icon: LucideIcons.plus,
                              label: 'Add task',
                              slim: slim,
                              main: true,
                              onTap: onAdd,
                            ),
                            placeRow(
                              Places.search,
                              LucideIcons.search,
                              'Search',
                            ),
                            placeRow(
                              Places.project(store.inboxId),
                              LucideIcons.inbox,
                              'Inbox',
                              count: store.openCount(store.inboxId),
                            ),
                            tabRow(
                              0,
                              LucideIcons.calendarCheck,
                              'Today',
                              count: store.tasksOn(store.today).length + late,
                            ),
                            tabRow(1, LucideIcons.calendarDays, 'Calendar'),
                            placeRow(
                              Places.filters,
                              LucideIcons.funnel,
                              'Filters and labels',
                            ),
                            tabRow(2, LucideIcons.timer, 'Focus'),
                            if (!slim)
                              _SideHeading(
                                'Plan and review',
                                open: showViews,
                                onTap: () =>
                                    store.setSetting(_views, !showViews),
                              ),
                            if (slim || showViews)
                              for (final v in Places.views)
                                placeRow(v.id, v.icon, v.name),
                          ],
                        ),
                      ),
                      if (!slim) ..._lists(context, store),
                      const SliverToBoxAdapter(child: SizedBox(height: 24)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool _isOpen(AppStore store, String id) =>
      tab == null && Places.same(store, place, id);

  List<Widget> _lists(BuildContext context, AppStore store) {
    final favorites = Places.favorites(store);
    final showFavorites = store.setting<bool>(_favorites) != false;
    final showProjects = store.setting<bool>(_projects) != false;
    return [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        sliver: SliverList.list(
          children: [
            if (favorites.isNotEmpty) ...[
              _SideHeading(
                'Favourites',
                open: showFavorites,
                onTap: () => store.setSetting(_favorites, !showFavorites),
              ),
              if (showFavorites)
                for (final f in favorites)
                  SideRow(
                    key: ValueKey(f.id),
                    icon: f.icon,
                    iconColor: f.color,
                    label: f.name,
                    count: f.count,
                    selected: _isOpen(store, f.id),
                    onTap: () => onPlace(f.id),
                    onMenu: () => _menu(context, store, f.id),
                  ),
            ],
            _SideHeading(
              'My projects',
              open: showProjects,
              onTap: () => store.setSetting(_projects, !showProjects),
              onAdd: () => editProject(context),
            ),
          ],
        ),
      ),
      if (showProjects) ...[
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          sliver: ProjectSliver(
            line: (row, depth) {
              final p = row.project;
              final id = Places.project(p.id);
              return SideRow(
                icon: p.isShared ? LucideIcons.users : LucideIcons.hash,
                iconColor: projectColor(p),
                label: p.name,
                count: store.openCount(p.id),
                indent: depth * 16,
                selected: _isOpen(store, id),
                onTap: () => onPlace(id),
                onMenu: () => _menu(context, store, id),
                isOpen: row.isParent ? !p.isCollapsed : null,
                onFold: () =>
                    store.updateProject(p.id, {'is_collapsed': !p.isCollapsed}),
              );
            },
          ),
        ),
        if (store.archivedProjects.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            sliver: SliverToBoxAdapter(
              child: SideRow(
                icon: LucideIcons.archive,
                label: 'Archived projects',
                count: store.archivedProjects.length,
                onTap: () => go(showArchived(context)),
              ),
            ),
          ),
      ],
    ];
  }

  void _menu(BuildContext context, AppStore store, String id) {
    final project = store.project(Places.idOf('project', id));
    if (project != null) go(projectMenu(context, project, fromPage: false));
    final filter = Places.idOf('filter', id);
    final saved = filter == null ? null : Places.filterOf(store, filter);
    if (saved != null) go(filterMenu(context, saved));
    final name = Places.idOf('label', id);
    final label = store.labels.where((l) => l.name == name).firstOrNull;
    if (label != null) go(labelMenu(context, label));
  }

  Widget _toggle(AppStore store, bool slim) => SideButton(
    LucideIcons.panelLeft,
    label: slim ? 'Show the sidebar' : 'Hide the sidebar',
    onPressed: () => toggle(store),
  );

  Widget _head(BuildContext context, AppStore store) {
    final c = context.ink;
    final full = store.user['full_name'] as String?;
    final name = store.isSignedIn && full != null && full.trim().isNotEmpty
        ? full.trim()
        : store.planName;
    final done = store.completedOn(store.today);
    return Row(
      children: [
        Expanded(
          child: Tooltip(
            message: '$done of ${store.dailyGoal} done today',
            child: InkWell(
              borderRadius: Corners.small,
              onTap: () => onPlace(Places.reports),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 4, 4),
                child: Row(
                  children: [
                    SizedBox.square(
                      dimension: 28,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          CircularProgressIndicator(
                            value: store.dailyGoal == 0
                                ? 1
                                : (done / store.dailyGoal).clamp(0, 1),
                            strokeWidth: 2,
                            color: c.accent,
                            backgroundColor: c.line,
                          ),
                          Center(
                            child: ExcludeSemantics(
                              child: Text(
                                name.characters.first.toUpperCase(),
                                textScaler: TextScaler.noScaling,
                                style: context.type.titleSmall?.copyWith(
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.type.titleSmall,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        SideButton(
          LucideIcons.settings,
          label: 'Settings',
          onPressed: () => onPlace(Places.settings),
        ),
        _toggle(store, false),
      ],
    );
  }
}

/// One line of the sidebar.
class SideRow extends StatelessWidget {
  const SideRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.iconColor,
    this.count = 0,
    this.indent = 0,
    this.selected = false,
    this.slim = false,
    this.main = false,
    this.onMenu,
    this.isOpen,
    this.onFold,
  });
  final IconData icon;
  final Color? iconColor;
  final String label;
  final int count;
  final double indent;
  final bool selected;

  /// Only the icon.
  final bool slim;

  /// The one that adds a task.
  final bool main;
  final VoidCallback onTap;

  /// What a right click opens. It is also on the page itself.
  final VoidCallback? onMenu;

  /// Null without anything to fold.
  final bool? isOpen;
  final VoidCallback? onFold;

  static double heightOf(BuildContext context) => hasMouse(context) ? 34 : 44;

  @override
  Widget build(BuildContext context) {
    final c = context.ink;
    final strong = selected || main;
    final text = strong ? c.accent : c.ink;
    final symbol = main
        ? Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle),
            child: Icon(icon, size: 15, color: c.onInk),
          )
        : Icon(
            icon,
            size: 18,
            color: iconColor ?? (selected ? c.accent : c.body),
          );
    final row = Material(
      color: !selected
          ? Colors.transparent
          : Paper.isOn
          ? c.tint
          : c.accent.withValues(alpha: context.isDark ? .18 : .12),
      borderRadius: Corners.small,
      child: InkWell(
        borderRadius: Corners.small,
        onTap: onTap,
        onSecondaryTap: onMenu,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: heightOf(context)),
          child: slim
              ? Center(child: symbol)
              : Padding(
                  padding: EdgeInsets.only(left: 9 + indent, right: 8),
                  child: Row(
                    children: [
                      SizedBox(width: 22, child: Center(child: symbol)),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.type.bodyMedium?.copyWith(
                            fontSize: 14,
                            color: text,
                            fontWeight: strong ? FontWeight.w600 : null,
                          ),
                        ),
                      ),
                      if (isOpen == null)
                        CountText(count)
                      else
                        FoldButton(
                          open: isOpen!,
                          what: 'sub-projects',
                          count: count,
                          size: 16,
                          side: SideButton.sideOf(context),
                          onPressed: onFold,
                        ),
                    ],
                  ),
                ),
        ),
      ),
    );
    return Semantics(
      button: true,
      selected: selected,
      label: slim ? label : null,
      child: slim ? Tooltip(message: label, child: row) : row,
    );
  }
}

class _SideHeading extends StatelessWidget {
  const _SideHeading(
    this.label, {
    required this.open,
    required this.onTap,
    this.onAdd,
  });
  final String label;
  final bool open;
  final VoidCallback onTap;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 18),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            button: true,
            expanded: open,
            child: InkWell(
              borderRadius: Corners.small,
              onTap: onTap,
              child: Container(
                constraints: BoxConstraints(
                  minHeight: SideRow.heightOf(context),
                ),
                padding: const EdgeInsets.only(left: 9),
                child: Row(
                  children: [
                    SizedBox(
                      width: 22,
                      child: Icon(
                        foldIcon(open: open),
                        size: 16,
                        color: context.ink.body,
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.type.titleSmall?.copyWith(
                          color: context.ink.body,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (onAdd != null)
          SideButton(LucideIcons.plus, label: 'Add project', onPressed: onAdd),
      ],
    ),
  );
}

/// A [QuietIcon] that is smaller where a mouse is used.
class SideButton extends StatelessWidget {
  const SideButton(
    this.icon, {
    super.key,
    required this.label,
    required this.onPressed,
    this.size = 18,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final double size;

  static double sideOf(BuildContext context) => hasMouse(context) ? 30 : 44;

  @override
  Widget build(BuildContext context) {
    final side = sideOf(context);
    return IconButton(
      onPressed: onPressed,
      tooltip: label,
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        minimumSize: Size.square(side),
        fixedSize: Size.square(side),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: Icon(icon, size: size, color: context.ink.body),
    );
  }
}
