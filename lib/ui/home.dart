import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kBackMouseButton;
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/models.dart';
import 'book_views.dart' show startCollection;
import 'discover_page.dart';
import 'episode_lists.dart';
import 'library_page.dart';
import 'player.dart';
import 'playlist_pages.dart';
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
    title: 'Books',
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

  /// Where the tabs are, once they are on the screen.
  static BuildContext? get context => _key.currentContext;

  /// Goes back one page. False when there is none to go back to.
  static bool back() => _key.currentState?._back() ?? false;

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int _tab = 0;
  final _seen = {0};
  final _navigators = [for (final _ in _tabs) GlobalKey<NavigatorState>()];

  /// What each tab shows on top, by the names the sidebar gave.
  late final _tops = [
    for (final _ in _tabs)
      _Top(
        () => WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() {});
        }),
      ),
  ];

  bool _back() {
    final navigator = _navigators[_tab].currentState;
    if (navigator == null || !navigator.canPop()) return false;
    unawaited(navigator.maybePop());
    return true;
  }

  /// Shows a page of the sidebar: in its tab, with nothing in between.
  void _go(int tab, String name, Widget page) {
    if (tab == _tab && _tops[tab].name == name) return;
    void open() {
      final navigator = _navigators[tab].currentState;
      if (navigator == null) return;
      navigator.popUntil((r) => r.isFirst);
      unawaited(push(navigator.context, page, name: name));
    }

    if (tab == _tab) return open();
    final seen = _seen.contains(tab);
    setState(() {
      _tab = tab;
      _seen.add(tab);
    });
    if (seen) return open();
    WidgetsBinding.instance.addPostFrameCallback((_) => open());
  }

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

  /// The pages, which only know of the room that is left for them.
  Widget _pages(Room room, Size size, EdgeInsets padding) => Shell(
    room: room,
    child: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(padding: padding, size: size),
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
                        observers: [_tops[i]],
                        onGenerateRoute: (_) =>
                            CupertinoPageRoute<void>(builder: (_) => t.page),
                      ),
                    ),
                  ),
                ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final app = App.of(context);
    final safe = MediaQuery.paddingOf(context);
    final size = MediaQuery.sizeOf(context), room = Room.of(size);
    final home = ListenableBuilder(
      listenable: app.player,
      builder: (context, _) {
        final playing = app.player.isOpen;
        if (room == Room.tabs) {
          return _narrow(size, safe, playing ? MiniPlayer.height : 0);
        }
        final side = room == Room.rail ? _Rail.width : _Sidebar.width;
        // The bar of a window takes its room; the one of a tablet floats.
        final under = playing && onDesk
            ? PlayerBar.heightIn(size) + safe.bottom
            : 0.0;
        final pages = _pages(
          room,
          Size(size.width - side - safe.left, size.height - under),
          safe.copyWith(
            left: 0,
            bottom: !playing
                ? safe.bottom
                : onDesk
                ? 0
                : safe.bottom + MiniPlayer.height,
          ),
        );
        final top = _tops[_tab].name;
        final nav = room == Room.rail
            ? _Rail(_tab, _show)
            : _Sidebar(_tab, top, _show, _go);
        final line = Container(width: .5, color: context.colors.hair);
        return ColoredBox(
          color: context.colors.paper,
          child: onDesk
              ? Column(
                  children: [
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          nav,
                          line,
                          Expanded(child: pages),
                        ],
                      ),
                    ),
                    if (playing) const PlayerBar(),
                  ],
                )
              : Row(
                  children: [
                    nav,
                    line,
                    Expanded(
                      child: Stack(
                        children: [
                          Positioned.fill(child: pages),
                          if (playing)
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: safe.bottom,
                              child: const MiniPlayer(wide: true),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
        );
      },
    );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (done, _) async {
        if (done || _back()) return;
        if (_tab != 0) return setState(() => _tab = 0);
        await SystemNavigator.pop();
      },
      // The web's back button comes as a pop of its own.
      child: kIsWeb || !onDesk
          ? home
          : Listener(
              onPointerDown: (e) {
                if (e.buttons == kBackMouseButton) _back();
              },
              child: home,
            ),
    );
  }

  Widget _narrow(Size size, EdgeInsets safe, double mini) {
    const bar = 50.0;
    return Stack(
      children: [
        Positioned.fill(
          child: _pages(
            Room.tabs,
            size,
            safe.copyWith(bottom: safe.bottom + bar + mini),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (mini > 0) const MiniPlayer(),
              _TabBar(_tab, _show, bar, safe.bottom),
            ],
          ),
        ),
      ],
    );
  }
}

/// Keeps the name of the page on top.
class _Top extends NavigatorObserver {
  _Top(this.changed);
  final VoidCallback changed;
  String? name;

  void _set(Route<dynamic>? top) {
    final to = top == null || top.isFirst ? null : top.settings.name;
    if (to == name) return;
    name = to;
    changed();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // Further pages belong to the one they were opened from.
    if (route.settings.name != null) _set(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route.settings.name != null) _set(previousRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      didPop(route, previousRoute);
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

/// The tabs at the side of a window that is not wide.
class _Rail extends StatelessWidget {
  const _Rail(this.tab, this.onTap);
  final int tab;
  final ValueChanged<int> onTap;
  static const width = 84.0;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget item(String title, IconData icon, VoidCallback onTap, bool on) =>
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Semantics(
            selected: on,
            child: Tap(
              label: title,
              onTap: onTap,
              child: Container(
                width: double.infinity,
                height: 54,
                decoration: BoxDecoration(
                  color: on && !c.eink ? c.ink.withValues(alpha: .09) : null,
                  border: on ? c.edge : null,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 22, color: on ? c.ink : c.dim),
                    const SizedBox(height: 4),
                    ExcludeSemantics(
                      child: Text(
                        title,
                        maxLines: 1,
                        style: context.note.copyWith(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w500,
                          color: on ? c.ink : c.dim,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
    return ColoredBox(
      color: c.fill.withValues(alpha: .5),
      child: SafeArea(
        right: false,
        child: SizedBox(
          width: width,
          child: CustomScrollView(
            slivers: [
              const SliverPadding(padding: EdgeInsets.only(top: _above)),
              SliverList.list(
                children: [
                  for (final (i, t) in _tabs.indexed)
                    item(
                      t.title,
                      i == tab ? t.open : t.icon,
                      () => onTap(i),
                      i == tab,
                    ),
                ],
              ),
              SliverFillRemaining(
                hasScrollBody: false,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: item(
                      'Settings',
                      CupertinoIcons.gear,
                      () => openSettings(context),
                      false,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The Mac's three round buttons lie over the corner of the window.
const _above = kIsWeb ? 12.0 : 40.0;

/// Everything there is to go to.
class _Sidebar extends StatelessWidget {
  const _Sidebar(this.tab, this.top, this.onTab, this.onPage);
  final int tab;

  /// The name of the page on top, if it was opened from here.
  final String? top;
  final ValueChanged<int> onTab;
  final void Function(int tab, String name, Widget page) onPage;
  static const width = 244.0;

  @override
  Widget build(BuildContext context) {
    final c = context.colors, app = App.of(context);
    final lib = app.library, pods = app.podcasts;
    Widget row(
      String title,
      IconData icon,
      VoidCallback onTap,
      bool on, {
      int? count,
      List<MenuItem> Function()? menu,
    }) => Builder(
      builder: (context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 1),
        child: Semantics(
          selected: on,
          child: Tap(
            onTap: onTap,
            onLongPress: menu == null
                ? null
                : () => showMenuAt(context, menu()),
            child: Container(
              height: onDesk ? 34 : 38,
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
                  if ((count ?? 0) > 0) Text('$count', style: context.note),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    Widget head(
      String title,
      String label,
      void Function(BuildContext) onNew,
    ) => Padding(
      padding: const EdgeInsets.fromLTRB(22, 18, 14, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: context.note.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          Builder(
            builder: (context) => IconTap(
              CupertinoIcons.plus,
              label: label,
              size: 16,
              room: 28,
              color: c.dim,
              onTap: () => onNew(context),
            ),
          ),
        ],
      ),
    );
    Widget page(
      int tab,
      String name,
      String title,
      IconData icon,
      Widget page, {
      int? count,
      List<MenuItem> Function()? menu,
    }) => row(
      title,
      icon,
      () => onPage(tab, name, page),
      this.tab == tab && top == name,
      count: count,
      menu: menu,
    );
    return Container(
      width: width + MediaQuery.paddingOf(context).left,
      color: c.fill.withValues(alpha: .5),
      child: SafeArea(
        right: false,
        child: ListenableBuilder(
          listenable: Listenable.merge([lib, pods]),
          builder: (context, _) => Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.only(top: _above, bottom: 20),
                  children: [
                    for (final (i, t) in _tabs.indexed)
                      row(
                        t.title,
                        i == tab ? t.open : t.icon,
                        () => onTab(i),
                        i == tab && top == null,
                      ),
                    head(
                      'Podcasts',
                      'New playlist',
                      (_) => editPlaylist(context),
                    ),
                    page(
                      3,
                      'next',
                      'Up Next',
                      CupertinoIcons.text_insert,
                      const UpNextPage(),
                      count: pods.upNext.length,
                    ),
                    for (final p in pods.playlists)
                      page(
                        3,
                        'playlist:${p.id}',
                        p.title,
                        pictureOf(p),
                        PlaylistPage(p.id),
                        menu: () => [
                          MenuItem(
                            'Edit…',
                            () => editPlaylist(context, p),
                            icon: CupertinoIcons.slider_horizontal_3,
                          ),
                          if (pods.playlists.length > 1)
                            MenuItem(
                              'Put in Order…',
                              () => arrangePlaylists(context),
                              icon: CupertinoIcons.line_horizontal_3,
                            ),
                        ],
                      ),
                    page(
                      3,
                      'yours',
                      'Your Episodes',
                      CupertinoIcons.tray_full,
                      const YourEpisodes(),
                    ),
                    page(
                      3,
                      'discover',
                      'Discover',
                      CupertinoIcons.compass,
                      const DiscoverPage(),
                    ),
                    head(
                      'Collections',
                      'New collection',
                      (context) => startCollection(context, const []),
                    ),
                    page(
                      1,
                      'want',
                      'Want to Read',
                      CupertinoIcons.arrow_right_circle,
                      ShelfPage.want,
                      count: lib.wanted.length,
                    ),
                    for (final kind in ShelfKind.values)
                      for (final s in lib.shelves)
                        if (s.kind == kind)
                          page(
                            1,
                            'shelf:${s.id}',
                            s.name,
                            iconOfShelf(s),
                            ShelfPage.of(s),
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
