import 'package:material_ui/material_ui.dart';

/// Token warna terpusat GeoMag (Batch 1 — Figma UI-GeoMag).
///
/// Sumber warna tunggal untuk tema + komponen bersama. Jangan hardcode
/// warna baru di screen; tambahkan token di sini.
class AppColors {
  AppColors._();

  // ── Latar & permukaan ────────────────────────────────────────────
  /// Latar halaman (off-white).
  static const Color background = Color(0xFFF7F8F5);

  /// Kartu putih.
  static const Color card = Color(0xFFFFFFFF);

  /// Border kartu / komponen tipis.
  static const Color cardBorder = Color(0xFFE5E9E2);

  /// Kartu gelap (mis. kartu hitam Fluktuasi Real-Time, bottom nav pill hitam).
  static const Color black = Color(0xFF171A18);

  // ── Teks ─────────────────────────────────────────────────────────
  /// Teks utama.
  static const Color textPrimary = Color(0xFF171A18);

  /// Teks sekunder.
  static const Color textSecondary = Color(0xFF5C5F5C);

  /// Teks di atas kartu hitam / nav hitam.
  static const Color textOnBlack = Color(0xFFFFFFFF);
  static const Color textOnBlackMuted = Color(0xFFC9CDC6);

  // ── Aksen ────────────────────────────────────────────────────────
  /// Aksen lime.
  static const Color lime = Color(0xFFC6F36A);

  /// Lime gelap untuk teks/ikon di atas latar terang.
  static const Color limeDark = Color(0xFF4A6700);

  /// Lime gelap pekat untuk teks di atas aksen lime + logo.
  static const Color limeDarker = Color(0xFF141F00);

  /// Pill lime muda.
  static const Color limePill = Color(0xFFEFF3DC);

  /// Oranye peringatan.
  static const Color warningOrange = Color(0xFF964902);

  /// Heatmap oranye.
  static const Color heatmapOrange = Color(0xFFFF9B54);

  // ── Alias semantik ───────────────────────────────────────────────
  static const Color accent = lime;
  static const Color accentDark = limeDark;
  static const Color accentDarker = limeDarker;
  static const Color warning = warningOrange;
  static const Color success = limeDark;
  static const Color navBlack = black;
}

/// Radius terpusat.
class AppRadius {
  AppRadius._();

  /// Kartu standar.
  static const double card = 24.0;

  /// Pill / bottom nav / tombol pill.
  static const double pill = 9999.0;

  /// Komponen kecil.
  static const double small = 20.0;
}

/// Font family terpusat.
class AppFonts {
  AppFonts._();

  /// Font UI (Instrument Sans).
  static const String ui = 'Instrument Sans';

  /// Font angka (Red Hat Mono).
  static const String mono = 'Red Hat Mono';
}
