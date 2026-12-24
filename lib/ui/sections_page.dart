import 'package:flutter/cupertino.dart';

import '../app.dart';
import 'episodes.dart' show Handle;
import 'theme.dart';
import 'widgets.dart';

/// Puts the rows of a page in order, and hides some.
class SectionsPage extends StatelessWidget {
  const SectionsPage(this.title, this.page, this.all, {super.key});
  final String title;
  final String page;
  final List<Section> all;

  @override
  Widget build(BuildContext context) {
    final s = App.of(context).settings, c = context.colors;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final rows = s.arranged(page, all), hidden = s.hiddenRows;
        return SheetPage(
          title,
          const [],
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              sliver: DecoratedSliver(
                decoration: BoxDecoration(
                  color: c.fill.withValues(alpha: c.dark ? 1 : .75),
                  border: c.edge,
                  borderRadius: BorderRadius.circular(10),
                ),
                sliver: SliverReorderableList(
                  itemCount: rows.length,
                  onReorderItem: (a, b) => s.arrange(
                    page,
                    [...rows]
                      ..removeAt(a)
                      ..insert(b, rows[a]),
                  ),
                  proxyDecorator: (child, _, _) => DecoratedBox(
                    decoration: BoxDecoration(
                      color: c.fill,
                      border: c.edge,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: child,
                  ),
                  itemBuilder: (context, i) {
                    final name = '$page:${rows[i].name}';
                    return _SectionLine(
                      key: ValueKey(name),
                      index: i,
                      name: rows[i].label,
                      shown: !hidden.contains(name),
                      onShown: (on) => s.hideRow(name, !on),
                    );
                  },
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(32, 7, 32, 0),
              sliver: SliverToBoxAdapter(
                child: Text(
                  'Drag to put them in order. A section without books does '
                  'not show.',
                  style: context.note.copyWith(height: 1.3),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// A section, with an eye that is closed while the page goes without it.
class _SectionLine extends StatelessWidget {
  const _SectionLine({
    super.key,
    required this.index,
    required this.name,
    required this.shown,
    required this.onShown,
  });
  final int index;
  final String name;
  final bool shown;
  final ValueChanged<bool> onShown;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      height: 52,
      margin: const EdgeInsets.only(left: 16),
      padding: const EdgeInsets.only(right: 6),
      decoration: BoxDecoration(
        border: index == 0
            ? null
            : Border(top: BorderSide(color: c.hair, width: .5)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.label.copyWith(color: shown ? c.ink : c.dim),
            ),
          ),
          IconTap(
            shown ? CupertinoIcons.eye : CupertinoIcons.eye_slash,
            label: '${shown ? 'Hide' : 'Show'} $name',
            size: 22,
            color: shown ? c.ink : c.dim,
            onTap: () => onShown(!shown),
          ),
          Handle(index),
        ],
      ),
    );
  }
}
