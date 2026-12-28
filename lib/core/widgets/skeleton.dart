import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Loading placeholders shaped like the content they stand for, with a light
/// band sweeping over them (shimmer). Every loading screen and list uses
/// these; a small spinner stays only inside buttons and similar.
///
/// Own implementation instead of a package, for low-end phones and the web
/// app: `shimmer` and `skeletonizer` draw the whole subtree through a
/// ShaderMask (an offscreen layer every frame). Here each [Bone] paints one
/// rounded rectangle with a gradient, the gradient is shared by the whole
/// [Skeleton], and a frame only repaints: no build, no layout. The cards have
/// no blur (GlassContainer), which would be recomputed on every frame.
abstract final class SkeletonStyle {
  static const Color base = Color(0x1FFFFFFF);
  static const Color highlight = Color(0x4DFFFFFF);
  static const Color card = Color(0x1AFFFFFF); // GlassContainer's fill
  static const Color cardBorder = Color(0x2EFFFFFF);
  static const double radius = 8;
  static const double cardRadius = 20;
  static const Duration period = Duration(milliseconds: 1400);
}

/// Runs the shimmer for the [Bone]s below it and announces "Loading" to
/// screen readers. A Skeleton inside another one uses the outer shimmer.
/// Still when the system asks for no animations.
class Skeleton extends StatefulWidget {
  const Skeleton({super.key, required this.child});
  final Widget child;

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  _Shimmer? _shimmer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.dependOnInheritedWidgetOfExactType<_ShimmerScope>() != null) return;
    final controller = _controller ??= AnimationController(vsync: this, duration: SkeletonStyle.period);
    final width = MediaQuery.sizeOf(context).width;
    if (_shimmer?.width != width) _shimmer = _Shimmer(controller, width);
    if (MediaQuery.disableAnimationsOf(context)) {
      controller.stop();
    } else if (!controller.isAnimating) {
      controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shimmer = _shimmer;
    if (shimmer == null) return widget.child;
    return Semantics(
      label: Directionality.of(context) == TextDirection.rtl ? 'جارٍ التحميل' : 'Loading',
      container: true,
      child: ExcludeSemantics(
        // Its layer is what a frame repaints, and the origin of the gradient
        child: RepaintBoundary(child: _ShimmerScope(shimmer: shimmer, child: widget.child)),
      ),
    );
  }
}

class _ShimmerScope extends InheritedWidget {
  const _ShimmerScope({required this.shimmer, required super.child});
  final _Shimmer shimmer;

  @override
  bool updateShouldNotify(_ShimmerScope old) => old.shimmer != shimmer;
}

/// The gradient of the current frame, made once for all bones.
class _Shimmer {
  _Shimmer(this.animation, this.width);
  final Animation<double> animation;
  final double width;

  double? _at;
  ui.Shader? _shader;

  ui.Shader get shader {
    if (_shader == null || _at != animation.value) {
      _at = animation.value;
      final band = width * 0.6;
      final left = -band + (width + band) * animation.value;
      _shader = ui.Gradient.linear(
        Offset(left, 0),
        Offset(left + band, band * 0.25),
        const [SkeletonStyle.base, SkeletonStyle.highlight, SkeletonStyle.base],
        const [0, 0.5, 1],
      );
    }
    return _shader!;
  }
}

/// One placeholder shape: a line of text, a picture, a button. Without a
/// [width] it fills the available one. Must be below a [Skeleton].
class Bone extends LeafRenderObjectWidget {
  const Bone({super.key, this.width, this.height = 12, this.radius = SkeletonStyle.radius});
  const Bone.circle(double size, {super.key})
      : width = size,
        height = size,
        radius = size / 2;

  final double? width;
  final double height;
  final double radius;

  static _Shimmer _of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ShimmerScope>()!.shimmer;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderBone(_of(context), width, height, radius);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) => (renderObject as _RenderBone)
    ..shimmer = _of(context)
    ..setShape(width, height, radius);
}

class _RenderBone extends RenderBox {
  _RenderBone(this._shimmer, this._width, this._height, this._radius);

  _Shimmer _shimmer;
  set shimmer(_Shimmer value) {
    if (identical(value, _shimmer)) return;
    if (attached) _shimmer.animation.removeListener(markNeedsPaint);
    _shimmer = value;
    if (attached) _shimmer.animation.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  double? _width;
  double _height, _radius;
  void setShape(double? width, double height, double radius) {
    if (width == _width && height == _height && radius == _radius) return;
    _width = width;
    _height = height;
    _radius = radius;
    markNeedsLayout();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _shimmer.animation.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _shimmer.animation.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(Size(_width ?? (constraints.hasBoundedWidth ? constraints.maxWidth : 0), _height));

  @override
  void performLayout() => size = computeDryLayout(constraints);

  @override
  double computeMinIntrinsicWidth(double height) => _width ?? 0;
  @override
  double computeMaxIntrinsicWidth(double height) => _width ?? 0;
  @override
  double computeMinIntrinsicHeight(double width) => _height;
  @override
  double computeMaxIntrinsicHeight(double width) => _height;

  @override
  void paint(PaintingContext context, Offset offset) => context.canvas.drawRRect(
        RRect.fromRectAndRadius(offset & size, Radius.circular(_radius)),
        Paint()..shader = _shimmer.shader,
      );
}

/// GlassContainer's look without its blur.
class SkeletonCard extends StatelessWidget {
  const SkeletonCard({super.key, required this.child, this.padding = const EdgeInsets.all(14)});
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Container(
        padding: padding,
        decoration: BoxDecoration(
          color: SkeletonStyle.card,
          borderRadius: BorderRadius.circular(SkeletonStyle.cardRadius),
          border: Border.all(color: SkeletonStyle.cardBorder),
        ),
        child: child,
      );
}

/// Text lines of different lengths.
class SkeletonLines extends StatelessWidget {
  const SkeletonLines(this.count, {super.key});
  final int count;

  static const _widths = [0.85, 0.6, 0.72, 0.5];

  @override
  Widget build(BuildContext context) => Skeleton(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < count; i++)
              Padding(
                padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
                child: FractionallySizedBox(
                  alignment: AlignmentDirectional.centerStart,
                  widthFactor: _widths[i % _widths.length],
                  child: const Bone(),
                ),
              ),
          ],
        ),
      );
}

/// A list row: avatar and two lines (patients, cases, devices, messages).
class SkeletonRow extends StatelessWidget {
  const SkeletonRow({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Bone.circle(40),
            SizedBox(width: 12),
            Expanded(child: SkeletonLines(2)),
            SizedBox(width: 16),
            Bone(width: 44, height: 18, radius: 9),
          ],
        ),
      );
}

/// Rows in one card, as the grouped lists; [separate]: a card for each.
class SkeletonRows extends StatelessWidget {
  const SkeletonRows({super.key, this.count = 3, this.separate = false});
  final int count;
  final bool separate;

  @override
  Widget build(BuildContext context) => Skeleton(
        child: separate
            ? Column(
                children: [
                  for (var i = 0; i < count; i++)
                    Padding(
                      padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
                      child: const SkeletonCard(padding: EdgeInsets.zero, child: SkeletonRow()),
                    ),
                ],
              )
            : SkeletonCard(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Column(children: [for (var i = 0; i < count; i++) const SkeletonRow()]),
              ),
      );
}

/// A whole loading page. Longer than the screen is fine: the rest is cut off.
class SkeletonPage extends StatelessWidget {
  const SkeletonPage({super.key, required this.children, this.padding = const EdgeInsets.fromLTRB(14, 12, 14, 0)});

  /// A list page: section header and rows
  const SkeletonPage.list({Key? key, bool header = true, bool separate = false, EdgeInsetsGeometry? padding})
      : this(
          key: key,
          padding: padding ?? const EdgeInsets.fromLTRB(14, 12, 14, 0),
          children: header
              ? const [SkeletonHeader(), SkeletonRows(count: 8)]
              : separate
                  ? const [SkeletonRows(count: 8, separate: true)]
                  : const [SkeletonRows(count: 8)],
        );

  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Skeleton(
        child: SingleChildScrollView(
          physics: const NeverScrollableScrollPhysics(),
          padding: padding,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        ),
      );
}

/// A SectionHeader: bar, title and subtitle.
class SkeletonHeader extends StatelessWidget {
  const SkeletonHeader({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.only(bottom: 14),
        child: Row(
          children: [
            Bone(width: 4, height: 34, radius: 2),
            SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [Bone(width: 130, height: 14), SizedBox(height: 8), Bone(width: 90, height: 10)],
            ),
          ],
        ),
      );
}

/// A card with an icon, a title and [lines] of text (case summary, visit).
class SkeletonTextCard extends StatelessWidget {
  const SkeletonTextCard({super.key, this.lines = 3});
  final int lines;

  @override
  Widget build(BuildContext context) => Skeleton(
        child: SkeletonCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(children: [Bone.circle(34), SizedBox(width: 10), Bone(width: 120, height: 14)]),
              const SizedBox(height: 14),
              SkeletonLines(lines),
            ],
          ),
        ),
      );
}

/// Figures side by side in cards, [columns] to a row.
class SkeletonStats extends StatelessWidget {
  const SkeletonStats({super.key, this.count = 2, this.columns = 2});
  final int count;
  final int columns;

  @override
  Widget build(BuildContext context) => Skeleton(
        child: Column(
          children: [
            for (var start = 0; start < count; start += columns)
              Padding(
                padding: EdgeInsets.only(top: start == 0 ? 0 : 12),
                child: Row(
                  children: [
                    for (var i = start; i < start + columns; i++) ...[
                      if (i > start) const SizedBox(width: 12),
                      Expanded(
                        child: i < count
                            ? const SkeletonCard(
                                child: Column(
                                  children: [
                                    Bone.circle(34),
                                    SizedBox(height: 10),
                                    Bone(width: 44, height: 18),
                                    SizedBox(height: 8),
                                    FractionallySizedBox(widthFactor: 0.8, child: Bone(height: 10)),
                                  ],
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      );
}

/// SessionCalendar: month title, weekdays, day grid. [staff]: its taller cells.
class SkeletonCalendar extends StatelessWidget {
  const SkeletonCalendar({super.key, this.staff = false});
  final bool staff;

  @override
  Widget build(BuildContext context) => Skeleton(
        child: SkeletonCard(
          padding: const EdgeInsets.fromLTRB(10, 16, 10, 12),
          child: Column(
            children: [
              const Bone(width: 130, height: 16),
              const SizedBox(height: 18),
              for (var week = 0; week < 6; week++)
                Row(
                  children: [
                    for (var day = 0; day < 7; day++)
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: week == 0 ? 9 : 2, vertical: week == 0 ? 4 : 2),
                          child: week == 0
                              ? const Bone(height: 9, radius: 4)
                              : Bone(height: staff ? 68 : 36, radius: 10),
                        ),
                      ),
                  ],
                ),
              const SizedBox(height: 14),
              const SkeletonLines(1),
            ],
          ),
        ),
      );
}

/// A chart card: title, bars on an axis, legend.
class SkeletonChart extends StatelessWidget {
  const SkeletonChart({super.key});

  static const _bars = [0.45, 0.7, 0.55, 0.9, 0.65, 0.8, 0.4, 0.6];

  @override
  Widget build(BuildContext context) => Skeleton(
        child: SkeletonCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Bone(width: 150, height: 14),
              const SizedBox(height: 18),
              SizedBox(
                height: 170,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final h in _bars)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Bone(height: 170 * h, radius: 5),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              const Bone(height: 2, radius: 1),
              const SizedBox(height: 14),
              const SkeletonLines(1),
            ],
          ),
        ),
      );
}

/// A conversation: bubbles on both sides, from the bottom up.
class SkeletonChat extends StatelessWidget {
  const SkeletonChat({super.key});

  // Share of the width, height, sent by the user
  static const _bubbles = [
    (0.55, 40.0, false), (0.40, 40.0, true), (0.65, 58.0, false), (0.50, 40.0, true),
    (0.35, 40.0, false), (0.60, 58.0, true), (0.45, 40.0, false), (0.55, 40.0, true),
  ];

  @override
  Widget build(BuildContext context) => Skeleton(
        child: SingleChildScrollView(
          reverse: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch, // so that the sides below apply
            children: [
              for (final (width, height, mine) in _bubbles)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: FractionallySizedBox(
                    // Own messages are on the right in both languages
                    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                    widthFactor: width,
                    child: Bone(height: height, radius: 14),
                  ),
                ),
            ],
          ),
        ),
      );
}

/// A dropdown or text field whose choices are loading.
class SkeletonField extends StatelessWidget {
  const SkeletonField({super.key});

  @override
  Widget build(BuildContext context) => const Skeleton(child: Bone(height: 52, radius: 12));
}
