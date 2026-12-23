import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../data/library.dart';
import 'library_page.dart';
import 'player.dart';
import 'podcasts_page.dart';
import 'reading_now.dart';
import 'search_page.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'widgets.dart';

typedef _Tab = ({String title, IconData icon, IconData open, Widget page});

const List<_Tab> _tabs = [
  (
    title: 'Reading Now',
    icon: CupertinoIcons.book,
    open: CupertinoIcons.book_fill,
    page: ReadingNow(),
  ),
  (
    title: 'Library',
    icon: CupertinoIcons.square_stack,
    open: CupertinoIcons.square_stack_fill,
    page: LibraryPage(),
  ),
  (
    title: 'Audiobooks',
    icon: CupertinoIcons.headphones,
    open: CupertinoIcons.headphones,
    page: LibraryPage(audio: true),
  ),
  (
    title: 'Podcasts',
    icon: CupertinoIcons.antenna_radiowaves_left_right,
    open: CupertinoIcons.antenna_radiowaves_left_right,
    page: PodcastsPage(),
  ),
  (
    title: 'Search',
    icon: CupertinoIcons.search,
    open: CupertinoIcons.search,
    page: SearchPage(),
  ),
];

/// The tabs, each with its own way back, and the player above them.
class Home extends StatefulWidget {
  const Home({super.key});

  static final _key = GlobalKey<_HomeState>();
  static Widget create() => Home(key: _key);

  /// Opens a page in the tab that is showing.
  static void open(Widget page) {
    final s = _key.currentState;
    final navigator = s?._navigators[s._tab].currentState;
    if (navigator != null) unawaited(push(navigator.context, page));
  }

  /// Opens a page on top of the tabs, whatever was there. False while the tabs
  /// are not on the screen yet.
  static bool openOver(Widget page) {
    final context = _key.currentContext;
    if (context == null) return false;
    Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
    open(page);
    return true;
  }

  static void show(int tab) => _key.currentState?._show(tab);

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int _tab = 0;
  final _seen = {0};
  final _navigators = [for (final _ in _tabs) GlobalKey<NavigatorState>()];

  void _show(int tab) {
    if (tab == _tab) {
      _navigators[tab].currentState?.popUntil((r) => r.isFirst);
      return;
    }
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _tab = tab;
      _seen.add(tab);
    });
  }

  Widget _pages(EdgeInsets padding) => Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context).copyWith(padding: padding),
      child: Stack(
        children: [
          for (final (i, t) in _tabs.indexed)
            if (_seen.contains(i))
              Offstage(
                offstage: i != _tab,
                child: TickerMode(
                  enabled: i == _tab,
                  child: HeroControllerScope.none(
                    child: Navigator(
                      key: _navigators[i],
                      onGenerateRoute: (_) =>
                          CupertinoPageRoute<void>(builder: (_) => t.page),
                    ),
                  ),
                ),
              ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final app = App.of(context);
    final safe = MediaQuery.paddingOf(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (done, _) async {
        if (done) return;
        final went = await _navigators[_tab].currentState?.maybePop() ?? false;
        if (went) return;
        if (_tab != 0) return setState(() => _tab = 0);
        await SystemNavigator.pop();
      },
      child: ListenableBuilder(
        listenable: app.player,
        builder: (context, _) {
          final playing = app.player.isOpen;
          final mini = playing ? MiniPlayer.height : 0.0;
          if (context.isWide) {
            return ColoredBox(
              color: context.colors.paper,
              child: Row(
                children: [
                  _Sidebar(_tab, _show),
                  Container(width: .5, color: context.colors.hair),
                  Expanded(
                    child: Column(
                      children: [
                        Expanded(
                          child: _pages(
                            safe.copyWith(
                              left: 0,
                              bottom: playing ? 0 : safe.bottom,
                            ),
                          ),
                        ),
                        if (playing)
                          Padding(
                            padding: EdgeInsets.only(bottom: safe.bottom),
                            child: const MiniPlayer(wide: true),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }
          const bar = 50.0;
          return Stack(
            children: [
              Positioned.fill(
                child: _pages(safe.copyWith(bottom: safe.bottom + bar + mini)),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (playing) const MiniPlayer(),
                    _TabBar(_tab, _show, bar, safe.bottom),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _TabBar extends StatelessWidget {
  const _TabBar(this.tab, this.onTap, this.height, this.safe);
  final int tab;
  final ValueChanged<int> onTap;
  final double height;
  final double safe;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Frosted(
      color: c.paper.withValues(alpha: .86),
      child: Container(
        height: height + safe,
        padding: EdgeInsets.only(bottom: safe),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.hair, width: .5)),
        ),
        child: Row(
          children: [
            for (final (i, t) in _tabs.indexed)
              Expanded(
                child: Semantics(
                  selected: i == tab,
                  child: Tap(
                    label: t.title,
                    onTap: () => onTap(i),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          i == tab ? t.open : t.icon,
                          size: 24,
                          color: i == tab ? c.ink : c.dim,
                        ),
                        const SizedBox(height: 2),
                        ExcludeSemantics(
                          child: Text(
                            t.title,
                            maxLines: 1,
                            style: context.note.copyWith(
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                              color: i == tab ? c.ink : c.dim,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar(this.tab, this.onTap);
  final int tab;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors, lib = App.of(context).library;
    Widget row(String title, IconData icon, VoidCallback onTap, bool on) => Tap(
      onTap: onTap,
      child: Container(
        height: 38,
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 1),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: on && !c.eink ? c.ink.withValues(alpha: .09) : null,
          border: on ? c.edge : null,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: c.ink),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: on
                    ? context.strong.copyWith(fontSize: 15)
                    : context.small,
              ),
            ),
          ],
        ),
      ),
    );
    return Container(
      width: 244,
      color: c.fill.withValues(alpha: .5),
      child: SafeArea(
        right: false,
        child: ListenableBuilder(
          listenable: lib,
          builder: (context, _) => Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.only(top: 40, bottom: 20),
                  children: [
                    for (final (i, t) in _tabs.indexed)
                      row(
                        t.title,
                        i == tab ? t.open : t.icon,
                        () => onTap(i),
                        i == tab,
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(22, 24, 22, 8),
                      child: Text(
                        'Collections',
                        style: context.note.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    for (final s in lib.shelves)
                      row(
                        s.name,
                        s.id == wantShelf
                            ? CupertinoIcons.arrow_right_circle
                            : CupertinoIcons.folder,
                        () => Home.open(ShelfPage.of(s)),
                        false,
                      ),
                  ],
                ),
              ),
              row(
                'Settings',
                CupertinoIcons.gear,
                () => openSettings(context),
                false,
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }
}
