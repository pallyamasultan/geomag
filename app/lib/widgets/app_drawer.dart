import 'package:material_ui/material_ui.dart';

import '../database/app_database.dart';
import '../models/sensor_info.dart';
import '../screens/anomaly_map_screen.dart';
import '../screens/base_station_screen.dart';
import '../screens/calibration_screen.dart';
import '../screens/home_screen.dart';
import '../screens/noise_test_screen.dart';
import '../screens/room_thermometer_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/station_survey_screen.dart';
import '../screens/survey_quality_report_screen.dart';
import '../services/magnetometer_service.dart';
import '../theme/app_colors.dart';
import 'geomag_logo.dart';

/// Halaman aktif di Menu Drawer.
enum AppDrawerPage {
  beranda,
  survei,
  peta2d,
  suhu,
  kalibrasi,
  noise,
  qa,
  base,
  settings,
}

/// Menu Drawer HITAM (Figma frame 2:112 "Menu Navigasi Samping").
class AppDrawer extends StatefulWidget {
  final AppDrawerPage current;
  final AppDatabase database;
  final MagnetometerService? service;

  const AppDrawer({
    super.key,
    required this.current,
    required this.database,
    this.service,
  });

  @override
  State<AppDrawer> createState() => _AppDrawerState();
}

class _AppDrawerState extends State<AppDrawer> {
  Future<SensorInfo>? _sensorFuture;

  @override
  void initState() {
    super.initState();
    _sensorFuture = widget.service?.getSensorInfo();
  }

  void _popToRoot(NavigatorState nav) {
    if (nav.canPop()) nav.popUntil((route) => route.isFirst);
  }

  void _closeAndPush(Widget screen, {bool home = false}) {
    final nav = Navigator.of(context);
    if (nav.canPop()) nav.pop(); // tutup drawer
    _popToRoot(nav);
    if (home) return;
    nav.push(MaterialPageRoute(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    final service = widget.service;
    final db = widget.database;

    return Drawer(
      backgroundColor: AppColors.black,
      width: 332,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 10, 14),
              child: Row(
                children: [
                  const GeoMagLogo(size: 38),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Menu Instrumen\nGeofisika',
                      maxLines: 2,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        height: 1.15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white),
                    tooltip: 'Tutup Menu',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
                children: [
                  _item(
                    page: AppDrawerPage.beranda,
                    label: 'Beranda Utama',
                    icon: Icons.home_outlined,
                    onTap: () => _closeAndPush(
                      HomeScreen(service: service, database: db),
                      home: true,
                    ),
                  ),
                  _item(
                    page: AppDrawerPage.survei,
                    label: 'Survei Stasiun Rover',
                    icon: Icons.sensors_outlined,
                    onTap: () => _closeAndPush(
                      StationSurveyScreen(service: service, database: db),
                    ),
                  ),
                  _item(
                    page: AppDrawerPage.peta2d,
                    label: 'Peta Sebaran Batuan 2D',
                    icon: Icons.map_outlined,
                    onTap: () => _closeAndPush(
                      AnomalyMapScreen(database: db, service: service),
                    ),
                  ),
                  _item(
                    page: AppDrawerPage.suhu,
                    label: 'Hawa Suhu & Cuaca',
                    icon: Icons.thermostat_outlined,
                    onTap: () =>
                        _closeAndPush(RoomThermometerScreen(service: service)),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                    child: Divider(
                      color: Colors.white24,
                      height: 1,
                      thickness: 1,
                    ),
                  ),
                  _item(
                    page: AppDrawerPage.kalibrasi,
                    label: 'Kalibrasi Sensor (Angka 8)',
                    icon: Icons.screen_rotation_outlined,
                    orange: true,
                    onTap: () => _closeAndPush(
                      CalibrationScreen(service: service, database: db),
                    ),
                  ),
                  _item(
                    page: AppDrawerPage.noise,
                    label: 'Uji Kestabilan (Noise Floor)',
                    icon: Icons.analytics_outlined,
                    orange: true,
                    onTap: () => _closeAndPush(
                      NoiseTestScreen(service: service, database: db),
                    ),
                  ),
                  _item(
                    page: AppDrawerPage.qa,
                    label: 'Laporan Mutu Data (QA/QC)',
                    icon: Icons.fact_check_outlined,
                    orange: true,
                    onTap: () =>
                        _closeAndPush(SurveyQualityReportScreen(database: db)),
                  ),
                  _item(
                    page: AppDrawerPage.base,
                    label: 'Stasiun Pangkalan (Base)',
                    icon: Icons.radar_outlined,
                    orange: true,
                    onTap: () => _closeAndPush(
                      BaseStationScreen(service: service, database: db),
                    ),
                  ),
                  _item(
                    page: AppDrawerPage.settings,
                    label: 'Pengaturan & Ekspor CSV',
                    icon: Icons.settings_outlined,
                    orange: true,
                    onTap: () => _closeAndPush(
                      SettingsScreen(database: db, service: service),
                    ),
                  ),
                ],
              ),
            ),
            _buildFooter(),
          ],
        ),
      ),
    );
  }

  Widget _item({
    required AppDrawerPage page,
    required String label,
    required IconData icon,
    required VoidCallback onTap,
    bool orange = false,
  }) {
    final active = widget.current == page;
    final accent = orange ? AppColors.heatmapOrange : AppColors.lime;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.small),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              color: active ? AppColors.lime : Colors.transparent,
              borderRadius: BorderRadius.circular(AppRadius.small),
            ),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: active
                        ? AppColors.limeDarker
                        : accent.withValues(alpha: 0.13),
                    borderRadius: BorderRadius.circular(AppRadius.small * 0.65),
                  ),
                  child: Icon(
                    icon,
                    size: 19,
                    color: active ? AppColors.limeDarker : accent,
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: active ? AppColors.limeDarker : Colors.white,
                    ),
                  ),
                ),
                if (active)
                  const Icon(
                    Icons.chevron_right,
                    color: AppColors.limeDarker,
                    size: 18,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFooter() {
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 4, 10, 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(AppRadius.small),
        border: Border.all(color: Colors.white12),
      ),
      child: FutureBuilder<SensorInfo>(
        future: _sensorFuture,
        builder: (context, snapshot) {
          final info = snapshot.data;
          final chip = info?.name;
          final rate = info?.maxRateHz;
          return Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.limePill,
                  borderRadius: BorderRadius.circular(AppRadius.small * 0.6),
                ),
                child: const Icon(
                  Icons.memory,
                  size: 18,
                  color: AppColors.limeDark,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      chip == null || chip.isEmpty ? 'Chip' : 'Chip: $chip',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 11.5,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Sensor chip / rate',
                      style: TextStyle(color: Colors.white54, fontSize: 10),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: AppColors.lime.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
                child: Text(
                  rate == null
                      ? '— Live'
                      : '${rate.toStringAsFixed(0)} Hz Live',
                  style: const TextStyle(
                    color: AppColors.lime,
                    fontWeight: FontWeight.w800,
                    fontSize: 10,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
