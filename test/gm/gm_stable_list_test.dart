import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/gm/gm_stable_list.dart';

void main() {
  final ctrl = ScrollController();

  Widget list(List<String> ids) => MaterialApp(
    home: Scaffold(
      body: GmStableList(
        controller: ctrl,
        extent: 50,
        ids: ids,
        itemBuilder: (_, i) => InkWell(onTap: () {}, child: Text(ids[i])),
      ),
    ),
  );
  List<String> ch(int from, int to) => [for (var i = from; i < to; i++) 'k$i'];
  FocusNode node(WidgetTester t, String id) => Focus.of(t.element(find.text(id)));

  testWidgets('fokus och plats på skärmen följer kanalen', (t) async {
    await t.pumpWidget(list(ch(0, 60)));
    ctrl.jumpTo(1000);
    await t.pump();
    node(t, 'k24').requestFocus();
    await t.pump();
    final y = t.getTopLeft(find.text('k24')).dy;

    await t.pumpWidget(list(ch(3, 60)));
    await t.pump();
    expect(node(t, 'k24').hasPrimaryFocus, isTrue);
    expect(t.getTopLeft(find.text('k24')).dy, y);

    await t.pumpWidget(list(['ny1', 'ny2', ...ch(0, 70)]));
    await t.pump();
    expect(node(t, 'k24').hasPrimaryFocus, isTrue);
    expect(t.getTopLeft(find.text('k24')).dy, y);
  });

  testWidgets('en borttagen kanal lämnar över till grannen', (t) async {
    await t.pumpWidget(list(ch(0, 20)));
    node(t, 'k4').requestFocus();
    await t.pump();
    await t.pumpWidget(list([...ch(0, 4), ...ch(5, 20)]));
    await t.pump();
    expect(node(t, 'k5').hasPrimaryFocus, isTrue);
  });

  testWidgets('spelaren överst behåller fokus när listan läses om', (t) async {
    final nav = GlobalKey<NavigatorState>();
    final ids = ValueNotifier(ch(0, 20));
    await t.pumpWidget(MaterialApp(
      navigatorKey: nav,
      home: Scaffold(
        body: ValueListenableBuilder(
          valueListenable: ids,
          builder: (_, v, _) => GmStableList(
            controller: ctrl,
            extent: 50,
            ids: v,
            itemBuilder: (_, i) => InkWell(onTap: () {}, child: Text(v[i])),
          ),
        ),
      ),
    ));
    node(t, 'k4').requestFocus();
    await t.pump();
    final player = FocusNode();
    // Genomskinlig sida: listan under byggs om medan spelaren visas.
    nav.currentState!.push(PageRouteBuilder<void>(
      opaque: false,
      pageBuilder: (_, _, _) => Focus(autofocus: true, focusNode: player, child: const SizedBox.expand()),
    ));
    await t.pumpAndSettle();
    expect(player.hasPrimaryFocus, isTrue);
    ids.value = [...ch(0, 4), ...ch(5, 20)];
    await t.pumpAndSettle();
    expect(player.hasPrimaryFocus, isTrue);
    nav.currentState!.pop();
    await t.pumpAndSettle();
    expect(node(t, 'k5').hasPrimaryFocus, isTrue);
  });

  testWidgets('ett nytt första kort med autofocus tar inte fokus från sidan ovanpå', (t) async {
    final nav = GlobalKey<NavigatorState>();
    final ids = ValueNotifier(ch(0, 20));
    await t.pumpWidget(MaterialApp(
      navigatorKey: nav,
      home: Scaffold(
        body: ValueListenableBuilder(
          valueListenable: ids,
          builder: (context, v, _) => GmStableList(
            controller: ctrl,
            extent: 50,
            ids: v,
            itemBuilder: (_, i) => InkWell(autofocus: i == 0 && gmOnTop(context), onTap: () {}, child: Text(v[i])),
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
    final konto = FocusNode();
    nav.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => Focus(autofocus: true, focusNode: konto, child: const SizedBox.expand()),
    ));
    await t.pumpAndSettle();
    for (final next in [ch(100, 120), [...ch(0, 20), ...ch(100, 120)], ch(0, 20), <String>[], ch(40, 60)]) {
      ids.value = next;
      await t.pumpAndSettle();
      expect(konto.hasPrimaryFocus, isTrue, reason: 'efter byte till ${next.firstOrNull}');
    }
    // Sidan överst igen: första kortet får fokus.
    nav.currentState!.pop();
    await t.pumpAndSettle();
    expect(node(t, 'k40').hasPrimaryFocus, isTrue);
  });
}
