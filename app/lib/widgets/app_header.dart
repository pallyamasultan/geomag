import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import 'geomag_logo.dart';

/// Sticky App Header bersama: logo GeoMag + judul + tombol aksi.
///
/// Dipasang di `Scaffold.appBar`; Scaffold membuatnya tetap di atas saat
/// konten di-scroll. [action] adalah tombol aksi utama (mis. lime
/// "Catat Titik" dengan ikon plus); [actions] untuk ikon sekunder.
class AppHeader extends StatelessWidget implements PreferredSizeWidget {
  final String title;

  /// Subtitle kecil di bawah judul (Figma Batch 2). Opsional.
  final String? subtitle;

  /// Widget di sisi kiri judul (mis. tombol kembali). Kalau null, logo
  /// GeoMag yang tampil.
  final Widget? leading;

  /// Apakah logo GeoMag selalu ditampilkan di kiri judul.
  final bool showLogo;

  /// Tombol aksi tambahan di sisi kanan.
  final List<Widget> actions;

  /// Tombol aksi utama (pill lime). Opsional.
  final Widget? action;

  /// Override judul kiri (default title).
  final String? logoLabel;

  const AppHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.showLogo = true,
    this.actions = const [],
    this.action,
    this.logoLabel,
  });

  @override
  Size get preferredSize =>
      Size.fromHeight(kToolbarHeight + 4 + (subtitle == null ? 0 : 18));

  @override
  Widget build(BuildContext context) {
    final logoAndTitle = <Widget>[
      if (leading != null) ...[
        leading!,
        const SizedBox(width: 8),
      ] else if (showLogo) ...[
        const GeoMagLogo(size: 32),
        const SizedBox(width: 10),
      ],
      Flexible(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 19,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
              ),
            ),
            if (subtitle != null)
              Text(
                subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
          ],
        ),
      ),
    ];

    return AppBar(
      automaticallyImplyLeading: false,
      backgroundColor: AppColors.background,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleSpacing: 16,
      toolbarHeight: kToolbarHeight + 4,
      title: Row(children: logoAndTitle),
      actions: [
        ...actions,
        if (action != null) ...[
          const SizedBox(width: 4),
          Padding(padding: const EdgeInsets.only(right: 16), child: action!),
        ],
      ],
    );
  }
}

/// Tombol aksi lime pill standar (mis. "Catat Titik" dengan ikon plus).
class AppHeaderActionButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  const AppHeaderActionButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return ElevatedButton(
      onPressed: onPressed,
      style: ElevatedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        minimumSize: const Size(0, 40),
      ),
      child: icon == null
          ? Text(label)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18, color: AppColors.limeDarker),
                const SizedBox(width: 6),
                Text(label),
              ],
            ),
    );
  }
}
