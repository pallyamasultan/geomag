import 'package:material_ui/material_ui.dart';

/// Observer rute global.
///
/// Dipakai agar layar bisa menyegarkan data saat kembali dari layar lain,
/// misalnya Beranda setelah menyimpan profil Kalibrasi Angka 8.
final RouteObserver<PageRoute<dynamic>> appRouteObserver =
    RouteObserver<PageRoute<dynamic>>();
