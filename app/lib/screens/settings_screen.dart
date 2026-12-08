import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../database/app_database.dart';
import '../models/sensor_info.dart';
import '../services/magnetometer_service.dart';
import '../services/qgis_export_service.dart';
import '../theme/app_colors.dart';
import '../widgets/app_bottom_nav.dart';
import '../widgets/app_card.dart';
import '../widgets/app_drawer.dart';
import '../widgets/app_header.dart';
import 'anomaly_map_screen.dart';

/// Pengaturan & Ekspor Data Geofisika (Figma frame 2:993).
class SettingsScreen extends StatefulWidget {
  final AppDatabase database;
  final MagnetometerService? service;

  const SettingsScreen({super.key, required this.database, this.service});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  SensorInfo? _sensorInfo;

  int _surveyCount = 0;
  int _stationCount = 0;
  int _sampleCount = 0;
  bool _isLoadingStats = true;

  /// Ambang Noise Kritis (µT) dari `Devices.noiseFloor` kalau tersimpan (nT→µT).
  double? _noiseCriticalMicroT;

  @override
  void initState() {
    super.initState();
    _loadStats();
    _loadSensorInfo();
    _loadNoiseCritical();
  }

  Future<void> _loadStats() async {
    setState(() => _isLoadingStats = true);
    try {
      final stats = await widget.database.getDatabaseStats();
      if (mounted) {
        setState(() {
          _surveyCount = stats.surveys;
          _stationCount = stats.stations;
          _sampleCount = stats.samples;
          _isLoadingStats = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingStats = false);
    }
  }

  Future<void> _loadNoiseCritical() async {
    try {
      final device = await widget.database.getDevice('default-device');
      final noiseFloorNt = device?.noiseFloorNt;
      if (mounted && noiseFloorNt != null) {
        setState(() => _noiseCriticalMicroT = noiseFloorNt / 1000.0);
      }
    } catch (_) {
      // Belum ada nilai noise dari uji ketenangan.
    }
  }

  Future<void> _loadSensorInfo() async {
    if (widget.service == null) return;
    try {
      final info = await widget.service!.getSensorInfo();
      if (mounted) setState(() => _sensorInfo = info);
    } catch (_) {}
  }

  Future<void> _confirmFactoryReset() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.red),
            SizedBox(width: 8),
            Text('Reset Seluruh Data?'),
          ],
        ),
        content: const Text(
          'Tindakan ini akan menghapus permanen semua data survei, titik stasiun, '
          'sampel mentah, dan profil kalibrasi di HP ini.\n\n'
          'Aplikasi akan kembali bersih dari nol seperti baru dipasang. Apakah Anda yakin?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Ya, Hapus Semua'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      try {
        await widget.database.factoryResetDatabase();
        await _loadStats();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Semua data aplikasi berhasil direset bersih dari nol!',
              ),
              backgroundColor: Colors.green,
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Gagal mereset database: $e'),
              backgroundColor: Colors.red,
            ),
          );
        }
      }
    }
  }

  /// Ekspor seluruh sesi survei ke CSV memakai `QgisExportService` existing.
  Future<void> _exportEntireSurveyCsv() async {
    try {
      final db = widget.database;
      final stationRows = await db.select(db.stations).get();
      final resultRows = await db.select(db.stationResults).get();
      final anomalyRows = await db.select(db.anomalies).get();

      final resultMap = {for (final r in resultRows) r.stationId: r};
      final anomalyMap = {for (final a in anomalyRows) a.stationId: a};

      final markers = <MapStationMarker>[];
      for (final st in stationRows) {
        final result = resultMap[st.id];
        if (result == null) continue; // tidak menebak nilai yang tidak ada
        final anomaly = anomalyMap[st.id];

        markers.add(
          MapStationMarker(
            stationId: st.id,
            sequenceNumber: st.sequenceNumber,
            x: st.localX ?? 0.0,
            y: st.localY ?? 0.0,
            latitude: st.latitude,
            longitude: st.longitude,
            totalFieldNt: result.totalFieldMeanNt,
            diurnalCorrectionNt: anomaly?.diurnalCorrectionNt,
            fIgrfNt: anomaly?.fIgrfNt,
            deltaTNt: anomaly?.deltaTNt,
            isAccepted: result.isAccepted,
            qualityFlag: result.isAccepted
                ? 'ACCEPTED'
                : (result.rejectionReason ?? 'REJECTED'),
          ),
        );
      }

      final dir = await getApplicationDocumentsDirectory();
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      const exportService = QgisExportService();
      final file = await exportService.exportCsvToFile(
        stations: markers,
        filePath: '${dir.path}/geomag_session_all_$timestamp.csv',
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('CSV sesi survei diekspor:\n${file.path}'),
            backgroundColor: AppColors.limeDark,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal mengekspor CSV: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      drawer: AppDrawer(
        current: AppDrawerPage.settings,
        database: widget.database,
        service: widget.service,
      ),
      appBar: const AppHeader(
        title: 'Pengaturan & Data',
        subtitle: 'Konfigurasi & Ekspor',
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          // Kartu Konfigurasi Instrumen.
          AppCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _cardTitle('Konfigurasi Instrumen', Icons.tune_outlined),
                const SizedBox(height: 10),
                _settingRow(
                  title: 'Model IGRF-13',
                  subtitle: 'Koreksi medan utama bumi',
                  trailing: _pill('Otomatis (GPS)', lime: true),
                ),
                const Divider(color: AppColors.cardBorder, height: 18),
                _settingRow(
                  title: 'Ambang Noise Kritis',
                  subtitle: 'Peringatan deviasi standar',
                  trailing: _pill(
                    _noiseCriticalMicroT == null
                        ? '—'
                        : '${_noiseCriticalMicroT!.toStringAsFixed(2)} µT',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Kartu Manajemen Penyimpanan.
          AppCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _cardTitle('Manajemen Penyimpanan', Icons.storage_outlined),
                const SizedBox(height: 8),
                const Text(
                  'Format ekspor: QGIS GeoTIFF, Surfer/Oasis Montaj CSV, GeoJSON',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                ElevatedButton.icon(
                  icon: const Icon(
                    Icons.download,
                    size: 18,
                    color: AppColors.limeDarker,
                  ),
                  label: const Text('⬇ Ekspor Seluruh Sesi Survei (CSV)'),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: _exportEntireSurveyCsv,
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                  label: const Text('Bersihkan Cache Survei'),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: AppColors.card,
                    foregroundColor: AppColors.textPrimary,
                    side: const BorderSide(color: AppColors.cardBorder),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: _confirmFactoryReset,
                ),
                const SizedBox(height: 12),
                if (_isLoadingStats)
                  const Center(child: CircularProgressIndicator())
                else
                  Row(
                    children: [
                      Expanded(child: _statChip('Survei', '$_surveyCount')),
                      const SizedBox(width: 8),
                      Expanded(child: _statChip('Titik', '$_stationCount')),
                      const SizedBox(width: 8),
                      Expanded(child: _statChip('Sampel', '$_sampleCount')),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Reset penuh existing (tetap bisa diakses).
          AppCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _cardTitle('Reset & Penyimpanan', Icons.restart_alt_outlined),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.delete_forever, color: Colors.red),
                  label: const Text(
                    'Reset Seluruh Data Aplikasi (Mulai dari Nol)',
                    style: TextStyle(
                      color: Colors.red,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Colors.redAccent),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  onPressed: _confirmFactoryReset,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Informasi perangkat & sensor existing.
          AppCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle(
                  'Informasi Perangkat & Sensor',
                  Icons.sensors_outlined,
                ),
                const SizedBox(height: 8),
                _kv('Aplikasi', 'GeoMag v1.0.0'),
                _kv(
                  'Tipe Sensor',
                  _sensorInfo?.isUncalibrated == true
                      ? 'Uncalibrated (Presisi Tinggi)'
                      : 'Standar',
                ),
                _kv(
                  'Chip Magnetometer',
                  _sensorInfo?.name ?? 'Sensor Internal HP',
                ),
                _kv(
                  'Resolusi Sensor',
                  _sensorInfo?.resolutionMicroT == null
                      ? '—'
                      : '${_sensorInfo!.resolutionMicroT!.toStringAsFixed(3)} µT',
                ),
                _kv('Database Lokal', 'SQLite Drift (Offline)'),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
      bottomNavigationBar: AppBottomNav(
        current: AppNavTab.menu,
        database: widget.database,
        service: widget.service,
      ),
    );
  }

  Widget _cardTitle(String title, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 18, color: AppColors.limeDark),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }

  Widget _settingRow({
    required String title,
    required String subtitle,
    required Widget trailing,
  }) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        trailing,
      ],
    );
  }

  Widget _pill(String value, {bool lime = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: lime ? AppColors.limePill : AppColors.background,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Text(
        value,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: AppColors.limeDark,
        ),
      ),
    );
  }

  Widget _statChip(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(AppRadius.small),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
          Text(
            label,
            style: const TextStyle(
              fontSize: 10.5,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _kv(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 12))),
          Flexible(
            child: Text(
              value,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
