import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/foundation.dart';

import '../core/models.dart';
import 'storage.dart';

/// How the player is painted. Each look uses one ink on one ground.
enum PlayerLook {
  match('Match Appearance', 'White by day, black in dark mode'),
  white('White', 'Black on white, always'),
  black('Black', 'White on black, always'),
  cover('Cover Colour', "The cover's main colour, flat"),
  blurred('Blurred Cover', 'As in Apple Books');

  const PlayerLook(this.label, this.about);
  final String label;
  final String about;
}

enum PageTurn {
  curl('Curl'),
  slide('Slide'),
  none('None'),
  scroll('Scroll');

  const PageTurn(this.label);
  final String label;
}

enum ReaderTheme { white, sepia, gray, black }

enum BookSort {
  recent('Recent'),
  title('Title'),
  author('Author'),
  added('Date Added'),
  series('Series');

  const BookSort(this.label);
  final String label;
}

/// Which episodes come to the device by themselves.
enum KeepOffline {
  nothing('Nothing'),
  upNext('Up Next'),
  latest('New Releases');

  const KeepOffline(this.label);
  final String label;
}

/// What the user chose, kept as one document.
class Settings extends ChangeNotifier {
  Settings(this._storage);
  final Storage _storage;
  Json _values = {};

  Future<void> load() async {
    final text = await _storage.read('settings');
    if (text != null) _values = jsonDecode(text) as Json;
    notifyListeners();
  }

  void _set(String key, Object? value) {
    if (_values[key] == value) return;
    value == null ? _values.remove(key) : _values[key] = value;
    unawaited(_storage.write('settings', jsonEncode(_values)));
    notifyListeners();
  }

  T _get<T>(String key, T otherwise) {
    final v = _values[key];
    return v is T ? v : otherwise;
  }

  double _number(String key, double otherwise) =>
      (_values[key] as num?)?.toDouble() ?? otherwise;

  T _name<T extends Enum>(String key, List<T> all, T otherwise) =>
      all.where((e) => e.name == _values[key]).firstOrNull ?? otherwise;

  /// This installation, so that servers can tell its sessions apart.
  String device(String Function() make) {
    if (_values['device'] == null) _set('device', make());
    return _values['device'] as String;
  }

  // Appearance
  ThemeMode get theme => _name('theme', ThemeMode.values, ThemeMode.system);
  set theme(ThemeMode v) => _set('theme', v.name);

  /// For e-ink screens: plain white and nothing that moves.
  bool get paper => _get('paper', false);
  set paper(bool v) => _set('paper', v);

  // Library
  BookSort get sort => _name('sort', BookSort.values, BookSort.recent);
  set sort(BookSort v) => _set('sort', v.name);
  bool get list => _get('list', false);
  set list(bool v) => _set('list', v);
  int get dayGoal => _get('dayGoal', 5);
  set dayGoal(int v) => _set('dayGoal', v);
  int get yearGoal => _get('yearGoal', 3);
  set yearGoal(int v) => _set('yearGoal', v);

  // Player
  PlayerLook get look => _name('look', PlayerLook.values, PlayerLook.match);
  set look(PlayerLook v) => _set('look', v.name);
  int get back => _get('back', 15);
  set back(int v) => _set('back', v);
  int get forward => _get('forward', 15);
  set forward(int v) => _set('forward', v);

  /// The scrubber and the lock screen show the whole book, not the chapter.
  bool get whole => _get('whole', false);
  set whole(bool v) => _set('whole', v);
  double get volume => _number('volume', 1);
  set volume(double v) => _set('volume', v);

  /// Speeds are kept for each book and show, then for each kind.
  double speed(String? key, {bool podcast = false}) {
    final own = (_values['speeds'] as Json?)?[key] as num?;
    return own?.toDouble() ??
        _number(podcast ? 'podcastSpeed' : 'bookSpeed', 1);
  }

  void setSpeed(String key, double v) =>
      _set('speeds', {...?(_values['speeds'] as Json?), key: v});
  void setUsualSpeed(double v, {required bool podcast}) =>
      _set(podcast ? 'podcastSpeed' : 'bookSpeed', v);

  // Reader
  ReaderTheme get page => _name('page', ReaderTheme.values, ReaderTheme.white);
  set page(ReaderTheme v) => _set('page', v.name);

  /// Black pages when the device is in dark mode.
  bool get pageFollows => _get('pageFollows', true);
  set pageFollows(bool v) => _set('pageFollows', v);
  PageTurn get turn => _name('turn', PageTurn.values, PageTurn.curl);
  set turn(PageTurn v) => _set('turn', v.name);

  /// Empty for the book's own font.
  String get font => _get('font', '');
  set font(String v) => _set('font', v);
  double get textSize => _number('textSize', 19);
  set textSize(double v) => _set('textSize', v);
  double get lineHeight => _number('lineHeight', 1.4);
  set lineHeight(double v) => _set('lineHeight', v);
  double get margin => _number('margin', 28);
  set margin(double v) => _set('margin', v);
  bool get justify => _get('justify', true);
  set justify(bool v) => _set('justify', v);
  bool get bold => _get('bold', false);
  set bold(bool v) => _set('bold', v);

  /// Tapping either edge goes forward.
  bool get bothForward => _get('bothForward', false);
  set bothForward(bool v) => _set('bothForward', v);

  // Podcasts
  bool get skipAds => _get('skipAds', true);
  set skipAds(bool v) => _set('skipAds', v);
  bool get skipSponsors => _get('skipSponsors', true);
  set skipSponsors(bool v) => _set('skipSponsors', v);
  bool get skipPromos => _get('skipPromos', false);
  set skipPromos(bool v) => _set('skipPromos', v);
  bool get secondCopy => _get('secondCopy', true);
  set secondCopy(bool v) => _set('secondCopy', v);
  KeepOffline get keep =>
      _name('keep', KeepOffline.values, KeepOffline.nothing);
  set keep(KeepOffline v) => _set('keep', v.name);
  int get keepCount => _get('keepCount', 5);
  set keepCount(int v) => _set('keepCount', v);
  bool get deletePlayed => _get('deletePlayed', true);
  set deletePlayed(bool v) => _set('deletePlayed', v);

  /// Sends places and played marks to Pocket Casts too.
  bool get twoWay => _get('twoWay', false);
  set twoWay(bool v) => _set('twoWay', v);
}
