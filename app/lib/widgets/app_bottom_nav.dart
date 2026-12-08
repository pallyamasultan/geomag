import 'package:material_ui/material_ui.dart';

import '../database/app_database.dart';
import '../screens/anomaly_map_screen.dart';
import '../screens/room_thermometer_screen.dart';
import '../screens/station_survey_screen.dart';
import '../services/magnetometer_service.dart';
import '../theme/app_colors.dart';

/// Tab bottom nav.
enum AppNavTab { survei, peta2d, beranda, suhu, menu }

/// Bottom Nav pill HITAM 5 item bersama.
///
/// Item: Survei, Peta 2D, Beranda, Suhu, Menu. Item aktif lime.
/// Item **Menu** membuka daftar seluruh screen (total 9 screen aplikasi
/// tetap bisa dicapai). Tidak ada screen yang disembunyikan.
class AppBottomNav extends StatelessWidget {
  final AppNavTab current;

  /// Service sensor bersama kalau tersedia.
  final MagnetometerService? service;

  /// Database bersama.
  final AppDatabase database;

  const AppBottomNav({
    super.key,
    required this.current,
    required this.database,
    this.service,
  });

  // ── Navigasi ─────────────────────────────────────────────────────

  void _popToRoot(NavigatorState nav) {
    if (nav.canPop()) {
      nav.popUntil((route) => route.isFirst);
    }
  }

  void _push(BuildContext context, Widget screen) {
    final nav = Navigator.of(context);
    _popToRoot(nav);
    nav.push(MaterialPageRoute(builder: (_) => screen));
  }

  void _navigate(BuildContext context, AppNavTab tab) {
    if (tab == current && tab != AppNavTab.menu) return;
    switch (tab) {
      case AppNavTab.beranda:
        _popToRoot(Navigator.of(context));
      case AppNavTab.survei:
        _push(
          context,
          StationSurveyScreen(service: service, database: database),
        );
      case AppNavTab.peta2d:
        _push(context, AnomalyMapScreen(database: database, service: service));
      case AppNavTab.suhu:
        _push(context, RoomThermometerScreen(service: service));
      case AppNavTab.menu:
        Scaffold.of(context).openDrawer();
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.black,
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: Row(
          children: [
            _navItem(
              context,
              AppNavTab.survei,
              'Survei',
              Icons.sensors_outlined,
              Icons.sensors,
            ),
            _navItem(
              context,
              AppNavTab.peta2d,
              'Peta 2D',
              Icons.map_outlined,
              Icons.map,
            ),
            _navItem(
              context,
              AppNavTab.beranda,
              'Beranda',
              Icons.home_outlined,
              Icons.home,
            ),
            _navItem(
              context,
              AppNavTab.suhu,
              'Suhu',
              Icons.thermostat_outlined,
              Icons.thermostat,
            ),
            _navItem(context, AppNavTab.menu, 'Menu', Icons.menu, Icons.menu),
          ],
        ),
      ),
    );
  }

  Widget _navItem(
    BuildContext context,
    AppNavTab tab,
    String label,
    IconData icon,
    IconData activeIcon,
  ) {
    final selected = current == tab;
    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.pill),
          onTap: () => _navigate(context, tab),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
            margin: const EdgeInsets.symmetric(horizontal: 2),
            decoration: BoxDecoration(
              color: selected ? AppColors.lime : Colors.transparent,
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  selected ? activeIcon : icon,
                  size: 20,
                  color: selected
                      ? AppColors.limeDarker
                      : AppColors.textOnBlackMuted,
                ),
                const SizedBox(height: 3),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected
                        ? AppColors.limeDarker
                        : AppColors.textOnBlackMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
