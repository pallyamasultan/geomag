import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';

/// Kartu standar GeoMag: putih, border #E5E9E2, radius 24.
class AppCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final Color? color;
  final Color? borderColor;
  final double radius;
  final VoidCallback? onTap;
  final bool border;

  const AppCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.margin,
    this.color,
    this.borderColor,
    this.radius = AppRadius.card,
    this.onTap,
    this.border = true,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveColor = color ?? AppColors.card;
    final effectiveBorderColor = borderColor ?? AppColors.cardBorder;

    final container = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: effectiveColor,
        borderRadius: BorderRadius.circular(radius),
        border: border ? Border.all(color: effectiveBorderColor) : null,
      ),
      child: child,
    );

    final wrapped = onTap == null
        ? container
        : Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(radius),
              onTap: onTap,
              child: container,
            ),
          );

    if (margin != null) {
      return Padding(padding: margin!, child: wrapped);
    }
    return wrapped;
  }
}
