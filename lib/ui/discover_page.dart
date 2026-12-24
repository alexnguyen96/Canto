import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../podcasts/models.dart';
import '../podcasts/pocketcasts.dart';
import '../podcasts/podcasts.dart';
import '../servers/server.dart' show CoverSource;
import 'podcast_pages.dart';
import 'eink.dart';
import 'theme.dart';
import 'widgets.dart';

/// A list of shows that somebody put together.
class ShowList {
  const ShowList(
    this.shows, {
    this.title = '',
    this.about = '',
    this.picture = '',
    this.link = '',
    this.linkTitle = '',
  });
  factory ShowList.fromJson(Json j) => ShowList(
    [
      for (final p in (j['podcasts'] as List? ?? const []).cast<Json>())
        if (p['uuid'] is String) PocketCasts.show(p),
    ],
    title: j['title'] as String? ?? '',
    about: j['description'] as String? ?? '',
    picture: j['collection_image'] as String? ?? '',
    link: j['web_url'] as String? ?? '',
    linkTitle: j['web_title'] as String? ?? '',
  );
  final List<Show> shows;
  final String title;
  final String about;
  final String picture;
  final String link;
  final String linkTitle;
}

enum _Style { covers, ranked, small }

/// One part of the page.
class _Part {
  const _Part(this.title, this.address, this.style, {this.ranked = false});
  final String title;
  final String address;
  final _Style style;
  final bool ranked;
}

/// What Pocket Casts' editors and listeners bring up. When it cannot be
/// reached, Apple's most played shows stand in.
class DiscoverPage extends StatefulWidget {
  const DiscoverPage({super.key});

  /// Lists that were fetched, until the page is pulled down.
  static final _kept = <String, Future<ShowList>>{};
  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage> {
  Json? _layout;
  List<Json> _categories = const [];
  List<Show>? _instead;
  String? _problem;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_load());
  }

  static String get _country =>
      WidgetsBinding.instance.platformDispatcher.locale.countryCode
          ?.toLowerCase() ??
      'us';

  Future<void> _load() async {
    final pods = App.of(context).podcasts;
    DiscoverPage._kept.clear();
    try {
      final layout = await pods.pocketCasts.layout();
      if (!mounted) return;
      setState(() => _layout = layout);
      final source = [
        for (final i in (layout['layout'] as List).cast<Json>())
          if (i['type'] == 'categories') i['source'] as String,
      ].firstOrNull;
      if (source == null) return;
      final j = await pods.pocketCasts.listAt(source);
      if (mounted) {
        setState(() => _categories = (j['items'] as List).cast<Json>());
      }
    } catch (e) {
      if (_layout != null) return;
      try {
        final top = await pods.directory.top(country: _country);
        if (mounted) setState(() => _instead = top);
      } catch (_) {
        if (mounted) setState(() => _problem = '$e');
      }
    }
  }

  Map<String, String> get _regions => {
    for (final e in (_layout?['regions'] as Json? ?? const {}).entries)
      e.key: (e.value as Json)['name'] as String,
  };

  String get _region {
    final chosen = App.of(context).settings.region;
    if (_regions.containsKey(chosen)) return chosen;
    if (_regions.containsKey(_country)) return _country;
    return _layout?['default_region_code'] as String? ?? 'global';
  }

  /// Without the ones somebody paid for.
  List<_Part> get _parts {
    final region = _region;
    String fill(String s) => s
        .replaceAll('[regionCode]', region)
        .replaceAll('[regionName]', _regions[region] ?? 'Your Region');
    return [
      for (final i in (_layout!['layout'] as List).cast<Json>())
        if (i['type'] == 'podcast_list' &&
            i['sponsored'] != true &&
            i['category_id'] == null &&
            i['source'] is String &&
            (i['regions'] as List? ?? const []).contains(region))
          _Part(
            fill(i['title'] as String? ?? ''),
            fill(i['source'] as String),
            switch (i['summary_style']) {
              'small_list' => _Style.ranked,
              'carousel' || 'collection' || 'large_list' => _Style.covers,
              _ => _Style.small,
            },
            ranked: i['expanded_style'] == 'ranked_list',
          ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final settings = App.of(context).settings;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final parts = _layout == null ? const <_Part>[] : _parts;
        return LargePage(
          title: 'Discover',
          onRefresh: _load,
          trailing: _layout == null
              ? null
              : Tap(
                  label: 'Region',
                  minSize: 36,
                  onTap: () => showSheet<void>(
                    context,
                    (_) => _RegionSheet(_regions, _region),
                  ),
                  child: Icon(
                    CupertinoIcons.globe,
                    size: 22,
                    color: context.colors.ink,
                  ),
                ),
          slivers: [
            if (_layout == null)
              SliverToBoxAdapter(
                child: _problem != null
                    ? Empty('Nothing to show', _problem!)
                    : _instead == null
                    ? const Waiting()
                    : const SectionTitle('Most Played', top: 6),
              ),
            if (_instead case final top? when _layout == null)
              SliverList.builder(
                itemCount: top.length,
                itemBuilder: (_, i) => ShowRow(top[i], rank: i + 1),
              ),
            if (_categories.isNotEmpty)
              SliverToBoxAdapter(child: _Categories(_categories, _region)),
            SliverList.builder(
              itemCount: parts.length,
              itemBuilder: (_, i) => _PartView(
                parts[i],
                key: ValueKey(parts[i].address),
                first: i == 0,
              ),
            ),
          ],
        );
      },
    );
  }
}

Future<ShowList> _listAt(Podcasts pods, String address) =>
    DiscoverPage._kept[address] ??= pods.pocketCasts
        .listAt(address)
        .then(ShowList.fromJson);

class _Categories extends StatelessWidget {
  const _Categories(this.list, this.region);
  final List<Json> list;
  final String region;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 38,
    child: Sideways(
      (controller) => ListView.separated(
        controller: controller,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: list.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final name = list[i]['name'] as String;
          return Tap(
            onTap: () => push(
              context,
              ShowListPage(
                name,
                (list[i]['source'] as String).replaceAll(
                  '[regionCode]',
                  region,
                ),
                ranked: true,
              ),
            ),
            child: Container(
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 15),
              decoration: BoxDecoration(
                color: context.colors.fill,
                border: context.colors.edge,
                borderRadius: BorderRadius.circular(19),
              ),
              child: Text(
                name,
                style: context.small.copyWith(fontWeight: FontWeight.w500),
              ),
            ),
          );
        },
      ),
    ),
  );
}

class _PartView extends StatefulWidget {
  const _PartView(this.part, {super.key, required this.first});
  final _Part part;
  final bool first;
  @override
  State<_PartView> createState() => _PartViewState();
}

class _PartViewState extends State<_PartView> {
  Future<ShowList>? _list;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _list ??= _listAt(App.of(context).podcasts, widget.part.address);
  }

  @override
  Widget build(BuildContext context) {
    final part = widget.part;
    return FutureBuilder(
      future: _list,
      builder: (context, snap) {
        if (snap.hasError) return const SizedBox();
        final list = snap.data;
        if (list != null && list.shows.isEmpty) return const SizedBox();
        final shows = list?.shows ?? const <Show>[];
        final ranked = part.style == _Style.ranked;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionTitle(
              part.title,
              top: 28,
              onTap: () => push(
                context,
                ShowListPage(part.title, part.address, ranked: part.ranked),
              ),
            ),
            SizedBox(
              height: ranked ? 4 * 72 : 186,
              child: list == null
                  ? const Center(child: Spinner())
                  : ranked
                  ? _Charts(shows.take(20).toList())
                  : Sideways(
                      (controller) => ListView.separated(
                        controller: controller,
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        itemCount: shows.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 16),
                        itemBuilder: (_, i) => ShowTile(shows[i]),
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }
}

/// Ranked shows, four to a column, sideways.
class _Charts extends StatelessWidget {
  const _Charts(this.shows);
  final List<Show> shows;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = (box.maxWidth - 34).clamp(260.0, 380.0);
      return Sideways(
        (controller) => ListView.builder(
          controller: controller,
          scrollDirection: Axis.horizontal,
          physics: box.maxWidth < 500
              ? _Columns(width)
              : const BouncingScrollPhysics(),
          itemExtent: width,
          itemCount: (shows.length / 4).ceil(),
          itemBuilder: (_, column) => Column(
            children: [
              for (var i = column * 4; i < column * 4 + 4; i++)
                if (i < shows.length)
                  SizedBox(height: 72, child: ShowRow(shows[i], rank: i + 1)),
            ],
          ),
        ),
      );
    },
  );
}

/// Stops at the start of a column.
class _Columns extends ScrollPhysics {
  const _Columns(this.width, {super.parent});
  final double width;

  @override
  _Columns applyTo(ScrollPhysics? ancestor) =>
      _Columns(width, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(ScrollMetrics p, double velocity) {
    if (p.outOfRange) return super.createBallisticSimulation(p, velocity);
    final at = p.pixels / width;
    final to =
        ((velocity > 100
                    ? at.ceilToDouble()
                    : velocity < -100
                    ? at.floorToDouble()
                    : at.roundToDouble()) *
                width)
            .clamp(p.minScrollExtent, p.maxScrollExtent);
    if ((to - p.pixels).abs() < toleranceFor(p).distance) return null;
    return ScrollSpringSimulation(
      spring,
      p.pixels,
      to,
      velocity,
      tolerance: toleranceFor(p),
    );
  }
}

/// A show as its cover with the name beneath.
class ShowTile extends StatelessWidget {
  const ShowTile(this.show, {super.key, this.width = 136});
  final Show show;
  final double width;

  @override
  Widget build(BuildContext context) => Tap(
    onTap: () => push(context, ShowScreen(show)),
    child: SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: width,
            child: CoverView(
              App.of(context).podcasts.art(show),
              title: show.title,
              square: true,
              radius: 6,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            show.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: context.note.copyWith(color: context.colors.ink),
          ),
        ],
      ),
    ),
  );
}

/// All of one list.
class ShowListPage extends StatefulWidget {
  const ShowListPage(
    this.title,
    this.address, {
    super.key,
    this.ranked = false,
  });
  final String title;
  final String address;
  final bool ranked;
  @override
  State<ShowListPage> createState() => _ShowListPageState();
}

class _ShowListPageState extends State<ShowListPage> {
  Future<ShowList>? _list;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _list ??= _listAt(App.of(context).podcasts, widget.address);
  }

  Future<void> _followAll(List<Show> shows) async {
    final pods = App.of(context).podcasts;
    final some = [
      for (final s in shows)
        if (!pods.followsShow(s)) s,
    ];
    if (some.isEmpty ||
        !await confirm(
          context,
          'Follow ${plural(some.length, 'show')}?',
          'All of ${widget.title}.',
          'Follow',
        )) {
      return;
    }
    for (final s in some) {
      await pods.follow(s).catchError((Object _) {});
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _list,
    builder: (context, snap) {
      final list = snap.data;
      return LargePage(
        title: widget.title,
        trailing: list == null || widget.ranked || list.shows.length < 2
            ? null
            : Tap(
                minSize: 36,
                onTap: () => _followAll(list.shows),
                child: Text('Follow All', style: context.small),
              ),
        slivers: [
          if (list == null)
            SliverToBoxAdapter(
              child: snap.hasError
                  ? Empty('Nothing to show', '${snap.error}')
                  : const Waiting(),
            )
          else ...[
            if (list.picture.isNotEmpty || list.about.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (list.picture.isNotEmpty) ...[
                        SizedBox(
                          width: 92,
                          height: 92,
                          child: CoverView(
                            CoverSource(list.picture, list.picture),
                            title: list.title,
                            square: true,
                            radius: 6,
                          ),
                        ),
                        const SizedBox(width: 16),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              plain(list.about),
                              style: context.small.copyWith(height: 1.4),
                            ),
                            if (list.link.startsWith('http'))
                              Tap(
                                padding: const EdgeInsets.only(top: 6),
                                onTap: () => openLink(list.link),
                                child: Text(
                                  list.linkTitle.isEmpty
                                      ? 'Website'
                                      : list.linkTitle,
                                  style: context.small.copyWith(
                                    decoration: TextDecoration.underline,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            SliverList.builder(
              itemCount: list.shows.length,
              itemBuilder: (_, i) =>
                  ShowRow(list.shows[i], rank: widget.ranked ? i + 1 : null),
            ),
          ],
        ],
      );
    },
  );
}

class _RegionSheet extends StatelessWidget {
  const _RegionSheet(this.regions, this.now);
  final Map<String, String> regions;
  final String now;

  @override
  Widget build(BuildContext context) {
    final names = regions.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    return SheetPage('Region', root: true, [
      Group(
        children: [
          for (final MapEntry(key: code, value: name) in names)
            GroupRow(
              name,
              chevron: false,
              trailing: code == now
                  ? Icon(
                      CupertinoIcons.checkmark,
                      size: 18,
                      color: context.colors.ink,
                    )
                  : null,
              onTap: () {
                App.of(context).settings.region = code;
                Navigator.of(context, rootNavigator: true).pop();
              },
            ),
        ],
      ),
    ]);
  }
}
