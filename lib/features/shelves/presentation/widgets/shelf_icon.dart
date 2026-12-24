import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../domain/entities/shelf.dart';

/// Icon for a reading-log shelf or the Lists tab, matching the icons in the
/// Open Library "My Books" sidebar (see assets/icons/shelves/README.md).
class ShelfIcon extends StatelessWidget {
  /// Pseudo shelf key for the Lists tab icon
  static const listsKey = 'lists';

  static const _assets = {
    'currently-reading': 'assets/icons/shelves/currently-reading.svg',
    'want-to-read': 'assets/icons/shelves/want-to-read.svg',
    'already-read': 'assets/icons/shelves/already-read.svg',
    'stopped-reading': 'assets/icons/shelves/stopped-reading.svg',
    listsKey: 'assets/icons/shelves/lists.svg',
  };

  final String shelfKey;
  final double size;

  /// Defaults to the surrounding text colour, so the icon follows tab
  /// selection and disabled menu item styling.
  final Color? color;

  const ShelfIcon({
    super.key,
    required this.shelfKey,
    this.size = 18,
    this.color,
  });

  /// Whether an icon exists for [shelfKey]
  static bool hasIcon(String shelfKey) => _assets.containsKey(shelfKey);

  @override
  Widget build(BuildContext context) {
    final asset = _assets[shelfKey];
    if (asset == null) return SizedBox(width: size, height: size);

    final iconColor = color ??
        DefaultTextStyle.of(context).style.color ??
        IconTheme.of(context).color ??
        Theme.of(context).colorScheme.onSurface;

    return SvgPicture.asset(
      asset,
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(iconColor, BlendMode.srcIn),
      excludeFromSemantics: true,
    );
  }
}

/// A shelf's name with its icon, for "move to shelf" menu items
class ShelfMenuLabel extends StatelessWidget {
  final Shelf shelf;

  const ShelfMenuLabel({super.key, required this.shelf});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ShelfIcon(shelfKey: shelf.key),
        const SizedBox(width: 12),
        Flexible(child: Text(shelf.name)),
      ],
    );
  }
}
