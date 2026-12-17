// Goldenmonkey: herons bakgrund på Live-start, samma bilder och toning som i Vesper GM.
import 'package:flutter/material.dart';

import '../ui/widgets/bounded_network_image.dart';

const _bg = Color(0xFF06101A);

/// Bilderna till heron i den ordning de ska provas: bred och utan text först.
///
/// Guidens bilder från Gracenote har oftast titeln inbränd (p123_b_h10_ab.jpg); samma
/// program har nästan alltid en bild utan text (p123_i_h9_aa.jpg). En källa med bara
/// smala affischer ger ingen bild. Samma regel som gmHeroImages i Vesper GM.
List<String> gmHeroImages(String? image) {
  if (image == null || image.isEmpty || image.contains('emisiondof6.com')) return const [];
  final m = RegExp(r'^(https?://[a-z]+\.tmsimg\.com/assets/p\d+)_([a-z]+)_h\d+_').firstMatch(image);
  if (m == null || m[2] == 'i') return [image];
  return [
    for (final v in const ['h9_aa', 'h9_ab', 'h11_aa']) '${m[1]}_i_$v.jpg?w=1440&h=1080',
    image,
  ];
}

/// Programbilden uppe till höger med toningen över hela sidan. Samma yta som i Vesper GM
/// (1500 x 760 av 1920 x 1080).
class GmHeroBackdrop extends StatelessWidget {
  const GmHeroBackdrop(this.urls, {super.key});
  final List<String> urls;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Align(
        alignment: Alignment.topRight,
        child: FractionallySizedBox(
          widthFactor: 1500 / 1920,
          heightFactor: 760 / 1080,
          child: RepaintBoundary(child: GmHeroImage(urls)),
        ),
      ),
      const Positioned.fill(child: RepaintBoundary(child: GmHeroShade())),
    ],
  );
}

/// Första bilden som går att hämta, annars en tonad platta.
class GmHeroImage extends StatelessWidget {
  const GmHeroImage(this.urls, {super.key});
  final List<String> urls;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment(-0.6, -1),
            end: Alignment(0.6, 1),
            colors: [Color(0xFF2C5272), Color(0xFF13283C), Color(0xFF0A1826)],
            stops: [0, .55, 1],
          ),
        ),
      ),
      if (urls.isNotEmpty) KeyedSubtree(key: ValueKey(urls.first), child: _at(urls)),
    ],
  );

  Widget _at(List<String> urls) => urls.isEmpty
      ? const SizedBox.shrink()
      : BoundedNetworkImage(
          imageUrl: urls.first,
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          maxWidth: 1500,
          errorBuilder: (_, _, _) => _at(urls.sublist(1)),
        );
}

/// De två toningarna över programbilden: från vänster och nedifrån.
class GmHeroShade extends StatelessWidget {
  const GmHeroShade({super.key});

  @override
  Widget build(BuildContext context) => const Stack(
    fit: StackFit.expand,
    children: [
      DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [_bg, Color(0xD906101A), Color(0x4006101A), Color(0x0006101A)],
            stops: [.2, .42, .7, 1],
          ),
        ),
      ),
      DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [_bg, Color(0xE006101A), Color(0x0006101A)],
            stops: [.38, .55, .77],
          ),
        ),
      ),
    ],
  );
}
