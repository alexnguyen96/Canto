import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';

/// The system's font on Apple devices, Inter elsewhere.
String? get uiFont =>
    !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.macOS)
    ? null
    : 'Inter';

const serif = 'Canto Display';

/// The few colours there are. Books uses ink on paper and nothing else.
class Palette {
  const Palette({
    required this.dark,
    required this.paper,
    required this.card,
    required this.ink,
    required this.dim,
    required this.fill,
    required this.hair,
    this.eink = false,
  });

  final bool dark;

  /// Lines instead of tints, which e-ink can only do with dots.
  final bool eink;
  final Color paper;

  /// What lies on the paper: sheets, menus and groups of settings.
  final Color card;
  final Color ink;

  /// For what matters less.
  final Color dim;

  /// Behind buttons and fields.
  final Color fill;
  final Color hair;

  static const light = Palette(
    dark: false,
    paper: Color(0xffffffff),
    card: Color(0xffffffff),
    ink: Color(0xff000000),
    dim: Color(0xff75757a),
    fill: Color(0xffefeff0),
    hair: Color(0x2e3c3c43),
  );
  static const night = Palette(
    dark: true,
    paper: Color(0xff000000),
    card: Color(0xff1c1c1e),
    ink: Color(0xffffffff),
    dim: Color(0xff98989e),
    fill: Color(0xff242426),
    hair: Color(0x5c545458),
  );

  static const ink16 = Palette(
    dark: false,
    paper: Color(0xffffffff),
    card: Color(0xffffffff),
    ink: Color(0xff000000),
    dim: Color(0xff333333),
    fill: Color(0xffffffff),
    hair: Color(0xff000000),
    eink: true,
  );

  /// Around what has a tint elsewhere.
  BoxBorder? get edge => eink ? Border.all(color: ink) : null;

  static Palette of(BuildContext context) => context.isEink
      ? ink16
      : CupertinoTheme.brightnessOf(context) == Brightness.dark
      ? night
      : light;
}

/// Tells everything below that it is drawn on an e-ink screen.
class Eink extends InheritedWidget {
  const Eink({super.key, required this.on, required super.child});
  final bool on;
  @override
  bool updateShouldNotify(Eink oldWidget) => on != oldWidget.on;
}

const red = Color(0xffe0352b);

CupertinoThemeData themeOf(Brightness brightness, {bool eink = false}) {
  final p = eink
      ? Palette.ink16
      : brightness == Brightness.dark
      ? Palette.night
      : Palette.light;
  final text = TextStyle(
    inherit: false,
    fontFamily: uiFont ?? 'CupertinoSystemText',
    fontSize: 17,
    letterSpacing: uiFont == null ? -.41 : -.2,
    color: p.ink,
    decoration: TextDecoration.none,
  );
  return CupertinoThemeData(
    brightness: brightness,
    primaryColor: p.ink,
    primaryContrastingColor: p.paper,
    scaffoldBackgroundColor: p.paper,
    barBackgroundColor: eink ? p.paper : p.paper.withValues(alpha: .86),
    textTheme: CupertinoTextThemeData(
      primaryColor: p.ink,
      textStyle: text,
      actionTextStyle: text,
      navActionTextStyle: text,
      navTitleTextStyle: text.copyWith(fontWeight: FontWeight.w600),
      navLargeTitleTextStyle: text.copyWith(
        fontFamily: serif,
        fontSize: 34,
        fontWeight: FontWeight.w700,
        letterSpacing: -.3,
      ),
      tabLabelTextStyle: text.copyWith(fontSize: 10, letterSpacing: -.1),
    ),
  );
}

/// Text in the app's few sizes.
extension Type on BuildContext {
  Palette get colors => Palette.of(this);

  /// Nothing moves here, and there are two colours.
  bool get isEink => dependOnInheritedWidgetOfExactType<Eink>()?.on ?? false;
  TextStyle get _base => CupertinoTheme.of(this).textTheme.textStyle;

  TextStyle get body => _base;
  TextStyle get strong => _base.copyWith(fontWeight: FontWeight.w600);
  TextStyle get small => _base.copyWith(fontSize: 15, letterSpacing: -.2);
  TextStyle get note =>
      _base.copyWith(fontSize: 13, letterSpacing: -.08, color: colors.dim);
  TextStyle get section => _base.copyWith(
    fontFamily: serif,
    fontSize: 22,
    fontWeight: FontWeight.w700,
    letterSpacing: -.2,
  );
  TextStyle get headline => _base.copyWith(
    fontFamily: serif,
    fontSize: 28,
    fontWeight: FontWeight.w700,
    letterSpacing: -.3,
    height: 1.15,
  );

  /// Wide enough for a sidebar.
  bool get isWide => MediaQuery.sizeOf(this).width >= 820;
}

/// Black or white, whichever reads better on [ground].
Color inkOn(Color ground) {
  final l = ground.computeLuminance();
  return 1.05 / (l + .05) >= (l + .05) / .05
      ? const Color(0xffffffff)
      : const Color(0xff000000);
}
