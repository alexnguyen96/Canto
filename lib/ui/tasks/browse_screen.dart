import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models.dart';
import '../common/app_scope.dart';
import '../common/format.dart';
import '../common/kit.dart';
import 'project_list.dart';
import 'project_screen.dart';
import 'search_screen.dart';
import '../places.dart';
import '../settings/settings_screen.dart';
import '../common/theme.dart';

/// Everything besides the other tabs, on a phone. A wide window has all of it
/// in the sidebar instead.
class BrowseScreen extends StatelessWidget {
  const BrowseScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final favorites = Places.favorites(store);
    return Screen(
      title: const TwoTone('Browse', 'everything', plain: 'Browse'),
      subtitle: store.isSignedIn
          ? store.user['full_name'] as String?
          : store.planName,
      onRefresh: store.isSignedIn ? store.sync : null,
      actions: [
        const SearchButton(),
        QuietIcon(
          LucideIcons.settings,
          label: 'Settings',
          onPressed: () => push(context, const SettingsScreen()),
        ),
      ],
      // Below the children.
      slivers: [
        const SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: Screen.side),
          sliver: ProjectSliver(),
        ),
        if (store.archivedProjects.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: Screen.side),
            sliver: SliverToBoxAdapter(
              child: PlusAction(
                plural(store.archivedProjects.length, 'archived project'),
                icon: LucideIcons.archive,
                onPressed: () => showArchived(context),
              ),
            ),
          ),
      ],
      children: [
        _InboxCard(store.inboxId),
        const Gap(8),
        for (final v in [
          (
            id: Places.filters,
            name: 'Filters and labels',
            icon: LucideIcons.funnel,
          ),
          ...Places.views,
        ])
          Line(
            title: v.name,
            icon: v.icon,
            trailing: _arrow(context),
            onTap: () => push(context, Places.page(v.id)),
          ),
        if (favorites.isNotEmpty) ...[
          const Heading('Your', 'favourites'),
          for (final f in favorites)
            Line(
              title: f.name,
              icon: f.icon,
              iconColor: f.color,
              trailing: CountText(f.count),
              onTap: () => push(context, Places.page(f.id)),
            ),
        ],
        Heading(
          'Your',
          'projects',
          trailing: PlusAction(
            'Add project',
            onPressed: () => editProject(context),
          ),
        ),
      ],
    );
  }

  static Widget _arrow(BuildContext context) =>
      Icon(LucideIcons.chevronRight, size: 16, color: context.ink.faint);
}

/// The Inbox as the reference's outlined card with its first tasks.
class _InboxCard extends StatelessWidget {
  const _InboxCard(this.id);
  final String id;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final List<Task> tasks = store.projectTasks(id);
    return LineCard(
      onTap: () => push(context, ProjectScreen(id)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const IconTile(LucideIcons.inbox),
              const SizedBox(width: 12),
              Expanded(child: Text('Inbox', style: context.type.titleMedium)),
              CountText(store.openCount(id)),
            ],
          ),
          const Gap(8),
          if (tasks.isEmpty)
            Text('Nothing waiting here.', style: context.type.bodySmall),
          for (final t in tasks.take(3))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Icon(LucideIcons.check, size: 13, color: context.ink.body),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      plain(t.title),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.type.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
