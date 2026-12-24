import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../data/covers.dart';
import '../data/settings.dart';
import '../servers/server.dart';
import 'theme.dart';

/// The player's two colours. Whatever is on it is this ink, or less of it.
class PlayerColors {
  const PlayerColors(
    this.ground,
    this.ink, {
    this.blurred = false,
    this.eink = false,
  });
  static const night = PlayerColors(Color(0xff000000), Color(0xffffffff));
  final Color ground;
  final Color ink;

  /// The cover lies out of focus behind it.
  final bool blurred;

  /// E-ink has few greys, and shows the light ones as dots.
  final bool eink;

  Color get dim => blurred
      ? ink.withValues(alpha: .8)
      : quiet(ink, ground, eink ? .85 : .62);
  Color get faint => ink.withValues(alpha: eink ? 1 : .16);
  bool get dark => ink.computeLuminance() > .5;

  /// For what is drawn elsewhere too.
  Palette get palette => Palette(
    dark: dark,
    paper: ground,
    card: ground,
    ink: ink,
    dim: dim,
    fill: Color.alphaBlend(ink.withValues(alpha: eink ? 0 : .12), ground),
    hair: faint,
    eink: eink,
  );

  static PlayerColors of(PlayerLook look, Palette app, Color? cover) {
    const white = Color(0xffffffff), black = Color(0xff000000);
    switch (look) {
      case PlayerLook.match:
        return PlayerColors(app.paper, app.ink);
      case PlayerLook.white:
        return const PlayerColors(white, black);
      case PlayerLook.black:
        return const PlayerColors(black, white);
      case PlayerLook.cover:
        return cover == null
            ? PlayerColors(app.paper, app.ink)
            : PlayerColors(readable(cover), inkOn(readable(cover)));
      case PlayerLook.blurred:
        return PlayerColors(
          cover == null
              ? const Color(0xff3a3a3c)
              : Color.lerp(cover, black, .62)!,
          white,
          blurred: true,
        );
    }
  }
}

/// Finds the player's colours for a cover, and fades from the last ones.
class PlayerPaint extends StatefulWidget {
  const PlayerPaint({
    super.key,
    required this.cover,
    required this.builder,
    this.look,
  });
  final CoverSource? cover;
  final Widget Function(BuildContext context, PlayerColors colors) builder;

  /// Instead of the one from the settings, to show what it looks like.
  final PlayerLook? look;

  @override
  State<PlayerPaint> createState() => _PlayerPaintState();
}

class _PlayerPaintState extends State<PlayerPaint> {
  Color? _color;
  CoverSource? _of;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _find();
  }

  @override
  void didUpdateWidget(PlayerPaint oldWidget) {
    super.didUpdateWidget(oldWidget);
    _find();
  }

  Future<void> _find() async {
    final cover = widget.cover;
    if (cover == _of) return;
    _of = cover;
    final c = cover == null ? null : await App.of(context).covers.color(cover);
    if (mounted && _of == cover) setState(() => _color = c);
  }

  @override
  Widget build(BuildContext context) {
    final s = App.of(context).settings;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final look = widget.look ?? (s.paper ? s.look.onPaper : s.look);
        final to = PlayerColors.of(look, context.colors, _color);
        if (s.paper) {
          return widget.builder(
            context,
            PlayerColors(to.ground, to.ink, eink: true),
          );
        }
        return TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: to.ground),
          duration: const Duration(milliseconds: 350),
          builder: (context, ground, _) => widget.builder(
            context,
            PlayerColors(ground!, to.ink, blurred: to.blurred),
          ),
        );
      },
    );
  }
}

/// The ground itself, with the cover in it when the look asks for that.
class PlayerGround extends StatelessWidget {
  const PlayerGround({
    super.key,
    required this.colors,
    required this.cover,
    required this.child,
  });
  final PlayerColors colors;
  final CoverSource? cover;
  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: colors.ground,
    child: !colors.blurred || cover == null
        ? child
        : Stack(
            children: [
              Positioned.fill(
                child: ClipRect(
                  child: ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(sigmaX: 50, sigmaY: 50),
                    child: Transform.scale(
                      scale: 1.4,
                      child: Image(
                        image: ResizeImage(
                          CoverImage(App.of(context).covers, cover!),
                          width: 60,
                        ),
                        fit: BoxFit.cover,
                        // Even a white cover is dark enough for white then.
                        color: const Color(0x9e000000),
                        colorBlendMode: BlendMode.srcATop,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => const SizedBox(),
                        excludeFromSemantics: true,
                      ),
                    ),
                  ),
                ),
              ),
              child,
            ],
          ),
  );
}
