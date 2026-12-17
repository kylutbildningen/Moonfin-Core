// Goldenmonkey: gemensamma byggstenar för sidorna i Sappa-stil
// (menyrad, fokuserbara kort, rader som snäpper, rullande text).
import 'dart:async';

import 'package:flutter/material.dart';
import 'gm_stable_list.dart';

const gmBg = Color(0xFF06101A);
const gmMuted = Color(0xFFB9C9D6);
const gmAccent = Color(0xFF4FD1C5);
const gmChip = Color(0xD9285A7D);
const gmChanCard = Color(0xA6203448);

String gmHhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// "12 min", "1 tim 5 min", "<1 min".
String gmSpan(Duration d) {
  final secs = d.inSeconds;
  if (secs <= 60) return '<1 min';
  final m = (secs / 60).ceil();
  return m >= 60 ? '${m ~/ 60} tim${m % 60 > 0 ? ' ${m % 60} min' : ''}' : '$m min';
}

/// Fokuserbar yta för fjärrkontroll; scrollar in sig själv i bild.
class GmFocusable extends StatefulWidget {
  final Widget Function(bool focused) builder;
  final VoidCallback onPressed;
  final VoidCallback? onFocus;
  final bool autofocus;
  final FocusNode? focusNode;
  final BorderRadius radius;

  const GmFocusable({
    super.key,
    this.focusNode,
    required this.builder,
    required this.onPressed,
    this.onFocus,
    this.autofocus = false,
    this.radius = const BorderRadius.all(Radius.circular(12)),
  });

  @override
  State<GmFocusable> createState() => _GmFocusableState();
}

class _GmFocusableState extends State<GmFocusable> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) => InkWell(
    autofocus: widget.autofocus,
    focusNode: widget.focusNode,
    borderRadius: widget.radius,
    onTap: widget.onPressed,
    onFocusChange: (f) {
      setState(() => _focused = f);
      if (f) {
        widget.onFocus?.call();
        // Minsta möjliga scroll, så radens rubrik ovanför inte försvinner
        Scrollable.ensureVisible(context,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
            duration: const Duration(milliseconds: 150));
        Scrollable.ensureVisible(context,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
            duration: const Duration(milliseconds: 150));
      }
    },
    child: widget.builder(_focused),
  );
}

/// Kanalnamnet som textlogga där logga saknas, samma stil som på kanalkorten.
/// I en liten ruta bryts namnet på två rader och krymper tills hela ord ryms.
class GmTextLogo extends StatelessWidget {
  final String name;
  const GmTextLogo(this.name, {super.key});

  static const minSize = 8.0;

  static TextStyle _style(double size) =>
      TextStyle(color: Colors.white, fontSize: size, height: 1.1, fontWeight: FontWeight.w800);

  /// Största storleken, högst [max], där namnet ryms i [box] utan att ord delas.
  static double fit(String name, Size box, double max, [TextStyle base = const TextStyle()]) {
    for (var size = max; size > minSize; size--) {
      final p = TextPainter(
        text: TextSpan(text: name, style: base.merge(_style(size))),
        textDirection: TextDirection.ltr,
        maxLines: 2,
      )..layout(maxWidth: box.width);
      // minIntrinsicWidth är det längsta ordet
      final ok = !p.didExceedMaxLines && p.height <= box.height && p.minIntrinsicWidth <= box.width;
      p.dispose();
      if (ok) return size;
    }
    return minSize;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => Center(
      child: Text(name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          textScaler: TextScaler.noScaling,
          style: _style(fit(name, box.biggest, 18, DefaultTextStyle.of(context).style))),
    ),
  );
}

/// Knapp i menyraden: vald = ljus, annars vit text utan bakgrund.
class GmPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onPressed;
  const GmPill({super.key, required this.label, required this.selected, required this.onPressed});

  @override
  Widget build(BuildContext context) => GmFocusable(
    radius: BorderRadius.circular(22),
    onPressed: onPressed,
    builder: (focused) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      decoration: BoxDecoration(
        color: selected ? const Color(0xFFE9F1F7) : Colors.transparent,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 2.5),
      ),
      child: Text(label,
          style: TextStyle(
              color: selected ? const Color(0xFF0A1420) : Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w600)),
    ),
  );
}

/// Rundad, halvgenomskinlig menyrad överst (samma som Live-start).
class GmMenuBar extends StatelessWidget {
  final List<Widget> children;
  final bool center;
  const GmMenuBar({super.key, required this.children, this.center = true});

  @override
  Widget build(BuildContext context) {
    final bar = Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0x99203448),
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: const Color(0x33FFFFFF)),
      ),
      child: ListView(
        shrinkWrap: true,
        scrollDirection: Axis.horizontal,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            children[i],
          ],
        ],
      ),
    );
    return center ? Center(child: bar) : bar;
  }
}

class GmTag extends StatelessWidget {
  final String text;
  final Color color;
  const GmTag(this.text, {super.key, this.color = gmChip});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6)),
    child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700)),
  );
}

/// Horisontell rad där [perView] kort syns (decimal = ett halvt kort sticker ut
/// i kanten) och scrollen alltid hamnar på en kortkant.
class GmSnapRow extends StatefulWidget {
  final double Function(double cardWidth) height;
  final double perView;
  final double gap;

  /// Ett unikt id per kort: markeringen följer med när raden läses om.
  final List<String> ids;
  final Widget Function(int index, double width, VoidCallback onFocused) itemBuilder;

  const GmSnapRow({
    super.key,
    required this.height,
    required this.perView,
    required this.gap,
    required this.ids,
    required this.itemBuilder,
  });

  @override
  State<GmSnapRow> createState() => _GmSnapRowState();
}

class _GmSnapRowState extends State<GmSnapRow> {
  static const _edge = 8.0;
  final _ctrl = ScrollController();
  int _first = 0;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _focus(int i, double step) {
    final full = widget.perView.floor();
    var first = _first;
    if (i < first) first = i;
    if (i > first + full - 1) first = i - full + 1;
    _first = first;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_ctrl.hasClients) return;
      final target = (first * step).clamp(0.0, _ctrl.position.maxScrollExtent);
      _ctrl.animateTo(target, duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final n = widget.perView;
      final w = (box.maxWidth - _edge - n.floor() * widget.gap) / n;
      final step = w + widget.gap;
      return SizedBox(
        height: widget.height(w),
        child: GmStableList(
          controller: _ctrl,
          axis: Axis.horizontal,
          padding: EdgeInsets.only(left: _edge, right: (48 - widget.gap).clamp(0.0, 48.0)),
          extent: step,
          ids: widget.ids,
          onShift: (n) => _first = (_first + n).clamp(0, widget.ids.length),
          itemBuilder: (_, i) => Padding(
            padding: EdgeInsets.only(right: widget.gap),
            child: widget.itemBuilder(i, w, () => _focus(i, step)),
          ),
        ),
      );
    },
  );
}

/// Rullar innehåll som inte får plats: väntar, glider till slutet, väntar, börjar om.
class GmAutoScroll extends StatefulWidget {
  final Widget child;
  final Axis axis;
  const GmAutoScroll({super.key, required this.child, this.axis = Axis.vertical});

  @override
  State<GmAutoScroll> createState() => _GmAutoScrollState();
}

class _GmAutoScrollState extends State<GmAutoScroll> {
  final _ctrl = ScrollController();
  bool _alive = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loop());
  }

  Future<void> _loop() async {
    while (_alive) {
      await Future<void>.delayed(const Duration(seconds: 3));
      if (!_alive || !_ctrl.hasClients) return;
      final max = _ctrl.position.maxScrollExtent;
      if (max <= 0) return;
      final ms = (max / 30 * 1000).clamp(2000, 30000).toInt();
      await _ctrl.animateTo(max, duration: Duration(milliseconds: ms), curve: Curves.linear);
      if (!_alive) return;
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!_alive || !_ctrl.hasClients) return;
      _ctrl.jumpTo(0);
    }
  }

  @override
  void dispose() {
    _alive = false;
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    controller: _ctrl,
    scrollDirection: widget.axis,
    physics: const NeverScrollableScrollPhysics(),
    child: widget.child,
  );
}

/// Titeln utan "Live:", "LIVE -", "Direkt:" först. "Live at the Apollo" är en titel och lämnas.
String gmStripLive(String t) {
  final m = RegExp(r'^\s*(?:live|direkt|en directo|directo)\s*(?::|\||[-–—](?=\s))\s*', caseSensitive: false)
      .firstMatch(t);
  return m == null || m.end >= t.length ? t : t.substring(m.end);
}
