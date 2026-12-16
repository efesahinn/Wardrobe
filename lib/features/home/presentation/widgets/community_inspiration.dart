import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';

/// Curated examples from bundled assets. This widget never reads user clothing.
class CommunityInspiration extends StatelessWidget {
  const CommunityInspiration({super.key});

  static const _looks = [
    _InspirationLook('Casual Everyday', 'Casual', [
      '01_white_t_shirt.png',
      '11_blue_jeans.png',
      '16_white_sneakers.png',
    ]),
    _InspirationLook('Winter Essentials', 'Winter', [
      '05_green_sweater.png',
      '12_black_pants.png',
      '09_black_puffer_jacket.png',
      '17_black_boots.png',
    ]),
  ];

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 10,
    children: [
      Text(
        'Community Inspiration',
        style: Theme.of(context).textTheme.titleLarge
            ?.copyWith(fontWeight: FontWeight.bold),
      ),
      Text(
        'Curated looks to inspire your next outfit.',
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: appMuted),
      ),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < _looks.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(child: _InspirationCard(look: _looks[i])),
          ],
        ],
      ),
    ],
  );
}

class _InspirationLook {
  const _InspirationLook(this.title, this.style, this.images);
  final String title;
  final String style;
  final List<String> images;
}

class _InspirationCard extends StatelessWidget {
  const _InspirationCard({required this.look});
  final _InspirationLook look;

  @override
  Widget build(BuildContext context) => Card.outlined(
    key: ValueKey('inspiration-${look.style}'),
    margin: EdgeInsets.zero,
    color: appCard,
    clipBehavior: Clip.antiAlias,
    child: Padding(
      padding: const EdgeInsets.all(9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 7,
        children: [
          SizedBox(
            height: 126,
            child: look.images.length == 3
                ? Row(
                    children: [
                      Expanded(child: _photo(look.images[0])),
                      const SizedBox(width: 3),
                      Expanded(
                        child: Column(
                          children: [
                            Expanded(child: _photo(look.images[1])),
                            const SizedBox(height: 3),
                            Expanded(child: _photo(look.images[2])),
                          ],
                        ),
                      ),
                    ],
                  )
                : Column(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Expanded(child: _photo(look.images[0])),
                            const SizedBox(width: 3),
                            Expanded(child: _photo(look.images[1])),
                          ],
                        ),
                      ),
                      const SizedBox(height: 3),
                      Expanded(
                        child: Row(
                          children: [
                            Expanded(child: _photo(look.images[2])),
                            const SizedBox(width: 3),
                            Expanded(child: _photo(look.images[3])),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
          Text(
            look.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          Text(
            look.style.toUpperCase(),
            maxLines: 1,
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: appMuted, letterSpacing: 1),
          ),
        ],
      ),
    ),
  );

  Widget _photo(String name) => ClipRRect(
    borderRadius: BorderRadius.circular(5),
    child: ColoredBox(
      color: appBackground,
      child: Image.asset(
        'assets/demo_wardrobe/$name',
        fit: BoxFit.contain,
        width: double.infinity,
        height: double.infinity,
      ),
    ),
  );
}
