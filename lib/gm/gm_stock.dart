// Goldenmonkey: guidens allmänna arkivbilder (filmrulle, biofåtöljer, popcorn ...).
//
// Ett program utan egen bild får en sådan av Gracenote, med titeln inbränd i den vanliga bilden.
// Här känns de igen på ett litet avtryck, så att appen kan visa kanalloggan i stället.
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../ui/widgets/bounded_network_image.dart';
import 'gm_hero.dart';

/// Hämtar en bild. Null om den inte finns, undantag om servern inte går att nå.
typedef GmFetch = Future<Uint8List?> Function(String url);

class GmStock {
  GmStock._();

  static GmFetch fetch = _get;
  static final Map<String, List<String>> _done = {};
  static final Map<String, Future<List<String>>> _busy = {};

  static bool _isGracenote(String? url) => url != null && url.contains('.tmsimg.com/assets/p');

  /// Svaret direkt när det redan är känt eller inte behöver kontrolleras, annars null.
  static List<String>? known(String? guide) => _isGracenote(guide) ? _done[guide] : gmHeroImages(guide);

  /// Programmets bilder i den ordning de ska provas, utan arkivbilder. Tom lista: programmet saknar egen bild.
  static Future<List<String>> images(String guide) async {
    final had = known(guide);
    if (had != null) return had;
    try {
      return _done[guide] = await (_busy[guide] ??= _check(guide));
    } catch (_) {
      return gmHeroImages(guide); // servern svarar inte: visa som vanligt, kontrollera igen nästa gång
    } finally {
      _busy.remove(guide);
    }
  }

  static Future<List<String>> _check(String guide) async {
    final all = gmHeroImages(guide);
    var stock = false;
    for (var i = 0; i < all.length; i++) {
      final url = all[i];
      // Guidens egen bild sist i listan är arkivbilden med titeln på, om de andra var arkivbilder
      if (i > 0 && i == all.length - 1) return stock ? const [] : [url];
      final bytes = await fetch('${url.split('?').first}?w=240&h=180');
      if (bytes == null) continue;
      if (!isStock(await print(bytes))) return all.sublist(i);
      stock = true;
    }
    return stock ? const [] : all;
  }

  static Future<Uint8List?> _get(String url) async {
    final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 6));
    if (r.statusCode >= 500) throw http.ClientException('${r.statusCode}');
    return r.statusCode == 200 ? r.bodyBytes : null;
  }

  /// Bildens avtryck: medelljuset i 8 x 6 rutor.
  static Future<List<int>> print(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    final image = (await codec.getNextFrame()).image;
    final w = image.width, h = image.height;
    final px = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    image.dispose();
    codec.dispose();
    return [
      for (var y = 0; y < 6; y++)
        for (var x = 0; x < 8; x++) _mean(px, w, x * w ~/ 8, (x + 1) * w ~/ 8, y * h ~/ 6, (y + 1) * h ~/ 6),
    ];
  }

  static int _mean(Uint8List px, int w, int x0, int x1, int y0, int y1) {
    var sum = 0;
    for (var y = y0; y < y1; y++) {
      for (var i = (y * w + x0) * 4; i < (y * w + x1) * 4; i += 4) {
        sum += px[i] * 299 + px[i + 1] * 587 + px[i + 2] * 114;
      }
    }
    final n = (x1 - x0) * (y1 - y0);
    return n <= 0 ? 0 : sum ~/ (n * 1000);
  }

  /// Samma motiv i två beskärningar skiljer högst 8 i medeltal. Riktiga programbilder ligger över det
  /// (prövat på 5 335 bilder ur guiden den 17 december 2026).
  static bool isStock(List<int> print) => _stock.any((s) {
    var diff = 0;
    for (var i = 0; i < 48; i++) {
      diff += (s[i] - print[i]).abs();
    }
    return diff <= 8 * 48;
  });

  static final List<List<int>> _stock = [
    for (final s in _prints) [for (var i = 0; i < 96; i += 2) int.parse(s.substring(i, i + 2), radix: 16)],
  ];

  @visibleForTesting
  static List<int> get debugFirst => _stock.first;

  static const _prints = [
    '13181e1b110e110d161a1d201e170f090f1d252b2927221a1825282c2e2a2a24152d2b3133211c1f0f28262a23232b23',
    '1011111415141312171d1d1f24292324252e30324a6e7d7223262d418c7268451e2229423721101313161b25170c0c0e',
    '25100b0100000000c355110930260000602e4d0b2b3800000e05147e2b1f0000290f29657f2705000000485833293e00',
    '0101012f29372c21010119533830373201183136483a322d010d30352928323d0101142532416e39010105191a5a2912',
    '000000000000000000000000030c02000000002a766c5e0700000025515a5b00020712274937511a0e1b31465757503e',
    '0f13181a27121b29141214231117251c191a1c1e121d1717363d2c1c1b15141a4348535937181b1930446291a3602d22',
    '2a0f0c0e0e0f244db8491a202a41b6f783673f557db7e0ce39415372858f7942405a65745c43341a5e756f683c2c2016',
    '4e5d4a5a322f22222921496f5c37282e4a263d6f596453443a43515247614e8c463e34273f4a4d826a625d3f2025203d',
    'b179513d3f4e6d8b363d5a6f43385b238eb7d7bf070d2a0bf7f9f8ed26020b1fab847fa144474007b7ddf2f7f0ae7e11',
    '12161b161a23201a141c3a241f362d2913223a30396a4b4c1f51744e6e8f755e1322381d315e5b3a141a1e2217141a14',
    '347c49297029507c292a1d1e5567615c1a170d3d857c86901c0e2634464560a01112173c433652aa434838275a313d49',
    'b6d3c8beb38f592ebadecbd2d3b46d34a6c0c8cce4c779368cabb4bcd8b9723373948c989f7f4c26726f5c6467533827',
    '01040d15140a0401020c43404c1c0802030f4d496f510e030208121c1f1a0c03040d1c32321f0c0308133053773e1707',
    '122a4d776e58290d38545a5648484a1b3967899985523a10203640352b1c3d0e1526193d5539190d0c0e10302f5f290c',
    '0000000210397f450000010826524e1e0000042f8178731500020a30525c6207020c1d34493753180d1c38576c64503a',
    '0a1236959039100c0f1534585f321410151b303842271d150c1b2d3f4a361a0e0d23385d8f6e231010263c55573d2616',
    '828d8473583c2817e8d6c0a6875e381de4e0d9ccb38b613aadb7b4a98f85575935566c6956504b3d0e0e14131a233325',
    '668071495b867b664e2d5009406c655f38225f1e35555a564747523837443a53543a3d5b484e4b46524f3036344f483e',
    '14141d1c1e191d22181d2723293845511b25282b4453442e1f2c2a2c3856332121312e2d324b1c21233233492f584335',
    '88959c9a85868f6ae0d7c5a6c1c4c8b7d8d9d697cfd1d1b5c7d3d6ba7137041bbdc8ccd1b86b040062757d7378871100',
    '447c9793623437396a95cfb76f1e3b3f827dad4b7a494a436592a150729b91452b3730188da08d4e7d775b4772816b66',
    '353435353231333033343b523726302f313b538c8d2e242c2f3b6b959d4518292e3744343f332b282d2f2f292c2f2928',
    '020d0d3cbbdaf3fe040834cde7f1e6f307323f9be2e1bfd2000a41a08584a9d30211254985a5acad0000020b0f161713',
    '2208201b1b29201d04341c3a22410b362c263b413f273f332e323d434a3e3f342a40424c4b504b433033424b5c656550',
    '0c100f0d1024569f11170e0e17335d7e1f160f101c51434122160e0f17213e191f130d0d10131b0f14120b0b0c0c1108',
    '4f6e3a3d393a3f3e9b6c575a665d75646655556aa0778c713e276367766b75562f29384b3c484d3217242431413c2e1a',
    'ad95775d322e302eb7a48e635b4a453cb0ab9a685a4d844eb3ada67c75797948abb0b1a2716d663da4a5b3baa4997c84',
    '140f0e1f2317451e120f0f20221952180f0f1253847c77162d32366f5130611f73716d5a303b2e48baa47c565768675a',
    '1f590b020203020105211e1102050c01030d161a1208210302070d141a102d040206192f33342405020c537e7d63481c',
    'dfa43b3c7aa05128e2ab274b98885429cd944c4a423a372ea6b3a784544330258c8c7a51241e333178804e11190f2323',
    '7f8e9aa0a29e98918c9aa8b2b8aba4a098a8b8c2c79badaf9eb3c3cecb9ba9a69cb6cad8db5666899bb4c2cdd19986bb',
    'bdbd8b70b2c7d9e57379598086b7d8f09aaeb0597678a1c59599ada6a2a78d967878796779bbb7977db1b06a78a9c0bf',
    '70655b698d865e4e6b44464a3e558a85645d6a633b383e5181887145511e131654505e6558291e20243a52859ca7835d',
    '0e0f1111110f0e0e1112152c4212100f222418181d1416211733301a181c2023151b1919181713181a27383a2d1b1212',
    '8ba485786f687c957adb818c85787c8cb7c396e4e4d4b8cdd76394e0f3eed8a5b2cd9286875f565a88988a7e7280767a',
    'c9ad8e7c74685a59d2b69a92a08b695a7b727097f1b45a41595f668ab57c463e5253554955453a38523c3b39453e3123',
    'dfecf3f6f6f1e9dbc39fa1f4f4af9994d27ad1ececda6ebbd078d9dedfdf77c3bc68c7c9cccd70b26b4867818274535c',
    '0f17161c131a1c081723222b2527260b1f2a262f302b2a0d1d27232d3229270b151d1a242c2317070d0f0e141c140a04',
    'a6a7a3a5988ea5afafaaa8a58f8f7385d6cfc1b18db98f93ced1d7ce9e897a90bfc2c2beb4877b99bbbcb2a9988f8e91',
    '5b42657b9ac5daab7b4d92d3d3e7efc7a9458be1d7e9d98ed390a2cacfcda07ef3ebb69a9281706de7edc9b2996c5d67',
    '03070c13110b0603040a12201b120905060c132620130b05070b11231f110a05121a316e78421f0f1015185a53221d19',
    '736b655c595455556d6e6a5d5050535564585a4d4355585a6758a7494b5151527388956f606d6c6aad649257a2b8bcbd',
    '242a383f4649423f2b637c7f85836d412d7a90a68881793c2639565056433a2b212321222138684321212122222b2b35',
    '23232324290b083322161c221c160303311115546d6117222e263a4131552e280d16140b111b161a0d0e0f1116110c0a',
    '919ca4a8a59f9a8e9ba9b3bab0a5a69ba8b7c2caa79cbaa7b2c2cdd4a793b99fb4c8d5de865566b5b1bfcbd0b37c93c1',
    '0d0d0f0f134545481d1c24315ce4db4d48466193cae6b32a47637991936d371f5a726e57412c26196d775338291c1816',
  ];
}

/// Bygger med programmets bilder utan arkivbilder: null tills de är kontrollerade, tom lista om programmet
/// saknar egen bild.
class GmGuideImages extends StatefulWidget {
  const GmGuideImages({super.key, required this.guide, required this.builder});
  final String? guide;
  final Widget Function(BuildContext context, List<String>? images) builder;

  @override
  State<GmGuideImages> createState() => _GmGuideImagesState();
}

class _GmGuideImagesState extends State<GmGuideImages> {
  List<String>? _images;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(GmGuideImages old) {
    super.didUpdateWidget(old);
    if (old.guide != widget.guide) _load();
  }

  void _load() {
    final guide = widget.guide;
    _images = GmStock.known(guide);
    if (_images != null || guide == null) return;
    unawaited(GmStock.images(guide).then((r) {
      if (mounted && widget.guide == guide) setState(() => _images = r);
    }));
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _images);
}

/// Programbild på ett kort eller i en ruta. Saknar programmet egen bild visas kanalloggan på mörk botten.
class GmProgramPicture extends StatelessWidget {
  const GmProgramPicture({
    super.key,
    required this.guide,
    required this.url,
    required this.logo,
    required this.name,
    this.maxWidth = 640,
  });

  /// Guidens bildadress, som avgör om bilden är en arkivbild. Null: okänt, [url] visas.
  final String? guide;

  /// Bilden som visas: guidens egen eller Polyfins kopia.
  final String? url;
  final String? logo;
  final String name;
  final int maxWidth;

  @override
  Widget build(BuildContext context) => GmGuideImages(
    guide: guide,
    builder: (_, images) {
      final has = guide != null && guide!.isNotEmpty;
      if (has && images == null) return const ColoredBox(color: gmLogoBg, child: SizedBox.expand());
      if (url == null || url!.isEmpty || (has && images!.isEmpty)) return GmLogoPlate(logo: logo, name: name);
      return BoundedNetworkImage(
        imageUrl: url!,
        fit: BoxFit.cover,
        maxWidth: maxWidth,
        errorBuilder: (_, _, _) => GmLogoPlate(logo: logo, name: name),
      );
    },
  );
}
