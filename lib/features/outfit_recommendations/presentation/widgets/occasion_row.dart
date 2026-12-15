import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../domain/outfit_engine.dart';

class OccasionRow extends StatelessWidget {
  const OccasionRow({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final Set<OutfitOccasion> selected;
  final ValueChanged<OutfitOccasion>? onSelected;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (final occasion in OutfitOccasion.values) ...[
        if (occasion != OutfitOccasion.casual) const SizedBox(width: 4),
        Expanded(
          child: Semantics(
            button: true,
            selected: selected.contains(occasion),
            child: Material(
              color: selected.contains(occasion)
                  ? appSage
                  : Theme.of(context).colorScheme.surfaceContainerLow,
              shape: StadiumBorder(
                side: BorderSide(
                  color: selected.contains(occasion)
                      ? appPrimary
                      : Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: onSelected == null ? null : () => onSelected!(occasion),
                child: SizedBox(
                  height: 40,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          occasion.label,
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: selected.contains(occasion)
                                ? appPrimary
                                : Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ],
  );
}
