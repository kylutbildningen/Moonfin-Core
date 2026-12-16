// Goldenmonkey: en lista som tål att läsas om.
//
//   När kanallistan får en ny version kan kanaler tillkomma och försvinna före
//   den markerade. Korten hör ihop med sitt id, så fokus följer med kanalen, och
//   scrollen flyttas lika långt så att kortet står kvar på skärmen. Försvinner
//   den markerade kanalen tar närmaste granne över. Ligger en annan sida överst
//   (spelaren) får den behålla fokus tills den stängs.
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Var kortet på plats [at] finns efter omläsningen: samma id, annars närmaste som finns kvar.
int gmFollow(List<String> before, int at, List<String> after) {
  final where = {for (final (i, k) in after.indexed) k: i};
  for (var i = at; i < before.length; i++) {
    if (where[before[i]] case final int to) return to;
  }
  for (var i = at - 1; i >= 0; i--) {
    if (where[before[i]] case final int to) return to;
  }
  return at.clamp(0, after.isEmpty ? 0 : after.length - 1);
}

/// Ligger sidan överst? Ett kort som skapas på nytt när listan byts får annars
/// fokus via autofocus även under en annan sida (spelaren, kontot), och nästa OK
/// hamnar då på fel ställe. Blir sidan överst igen slår autofocus till som vanligt.
bool gmOnTop(BuildContext context) => ModalRoute.isCurrentOf(context) ?? true;

class GmStableList extends StatefulWidget {
  const GmStableList({
    super.key,
    required this.controller,
    required this.extent,
    required this.ids,
    required this.itemBuilder,
    this.axis = Axis.vertical,
    this.padding = EdgeInsets.zero,
    this.onShift,
  });

  final ScrollController controller;

  /// Kortets längd med mellanrummet.
  final double extent;

  /// Ett unikt id per kort.
  final List<String> ids;
  final Widget Function(BuildContext context, int index) itemBuilder;
  final Axis axis;
  final EdgeInsets padding;

  /// Korten på skärmen har fått så här många fler (färre) före sig.
  final void Function(int shift)? onShift;

  @override
  State<GmStableList> createState() => _GmStableListState();
}

class _GmStableListState extends State<GmStableList> {
  final _nodes = <String, FocusNode>{};
  late Map<String, int> _at = _indexed();

  /// Kortet som ska ta över fokus, och var på skärmen det gamla låg.
  String? _heir;
  Offset _spot = Offset.zero;

  Map<String, int> _indexed() => {for (final (i, id) in widget.ids.indexed) id: i};

  /// Det markerade i kortet, även när en annan sida ligger överst.
  static FocusNode? _focusedIn(FocusNode item) {
    final f = item.enclosingScope?.focusedChild;
    return f != null && f.ancestors.contains(item) ? f : null;
  }

  @override
  void didUpdateWidget(GmStableList old) {
    super.didUpdateWidget(old);
    if (listEquals(old.ids, widget.ids)) return;
    _at = _indexed();
    if (old.ids.isEmpty || widget.ids.isEmpty) return;
    final c = widget.controller;
    String? marked;
    FocusNode? focus;
    for (final e in _nodes.entries) {
      focus = _focusedIn(e.value);
      if (focus != null) {
        marked = e.key;
        break;
      }
    }
    final scrolled = c.hasClients && c.offset > 0;
    if (marked == null && !scrolled) return;
    final from = marked != null
        ? old.ids.indexOf(marked)
        : (c.offset / old.extent).floor().clamp(0, old.ids.length - 1);
    if (from < 0) return;
    final to = gmFollow(old.ids, from, widget.ids);
    final shift = to - from;
    if (shift != 0 && c.hasClients) {
      final p = c.position;
      final max = p.maxScrollExtent + (widget.ids.length - old.ids.length) * widget.extent;
      p.correctBy((p.pixels + shift * widget.extent).clamp(0.0, max < 0 ? 0.0 : max) - p.pixels);
      widget.onShift?.call(shift);
    }
    if (marked != null && !_at.containsKey(marked)) {
      _heir = widget.ids[to];
      _spot = focus!.rect.center;
      WidgetsBinding.instance.addPostFrameCallback((_) => _inherit());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    ModalRoute.isCurrentOf(context);
    if (_heir != null) WidgetsBinding.instance.addPostFrameCallback((_) => _inherit());
  }

  void _inherit() {
    if (!mounted || _heir == null || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    final nodes = _nodes[_heir]?.traversalDescendants.toList() ?? const <FocusNode>[];
    _heir = null;
    if (nodes.isEmpty) return;
    double away(FocusNode n) {
      final r = n.rect;
      return _spot.dx < r.left ? r.left - _spot.dx : _spot.dx > r.right ? _spot.dx - r.right : 0;
    }

    nodes.reduce((a, b) => away(b) < away(a) ? b : a).requestFocus();
  }

  @override
  Widget build(BuildContext context) => ListView.builder(
    controller: widget.controller,
    scrollDirection: widget.axis,
    padding: widget.padding,
    itemExtent: widget.extent,
    itemCount: widget.ids.length,
    findChildIndexCallback: (key) => _at[(key as ValueKey<String>).value],
    itemBuilder: (context, i) => _Item(
      key: ValueKey(widget.ids[i]),
      id: widget.ids[i],
      nodes: _nodes,
      child: widget.itemBuilder(context, i),
    ),
  );
}

class _Item extends StatefulWidget {
  const _Item({super.key, required this.id, required this.nodes, required this.child});
  final String id;
  final Map<String, FocusNode> nodes;
  final Widget child;

  @override
  State<_Item> createState() => _ItemState();
}

class _ItemState extends State<_Item> {
  final _node = FocusNode(skipTraversal: true, canRequestFocus: false);

  @override
  void initState() {
    super.initState();
    widget.nodes[widget.id] = _node;
  }

  @override
  void dispose() {
    if (identical(widget.nodes[widget.id], _node)) widget.nodes.remove(widget.id);
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(focusNode: _node, child: widget.child);
}
