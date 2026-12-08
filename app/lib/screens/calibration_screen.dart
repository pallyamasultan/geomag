import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import '../database/app_database.dart';
import '../models/magnetometer_sample.dart';
import '../services/ellipsoid_calibration_service.dart';
import '../services/magnetometer_service.dart';
import '../services/sphere_coverage_tracker.dart';
import '../theme/app_colors.dart';
import '../widgets/app_bottom_nav.dart';
import '../widgets/app_card.dart';
import '../widgets/app_drawer.dart';
import '../widgets/app_header.dart';

/// Painter visualisasi bola orientasi 3D dan sektor cakupan.
class SphereCoveragePainter extends CustomPainter {
  final SphereCoverageTracker tracker;
  final double? currentUx;
  final double? currentUy;
  final double? currentUz;

  const SphereCoveragePainter({
    required this.tracker,
    this.currentUx,
    this.currentUy,
    this.currentUz,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = min(size.width, size.height) / 2.2;

    // Background bola
    final bgPaint = Paint()
      ..color = const Color(0xFF1E293B)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, radius, bgPaint);

    // Border bola
    final borderPaint = Paint()
      ..color = Colors.blueGrey.shade400
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    canvas.drawCircle(center, radius, borderPaint);

    // Garis ekuator dan meridian
    final gridPaint = Paint()
      ..color = Colors.blueGrey.withValues(alpha: 0.4)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    canvas.drawLine(
      Offset(center.dx - radius, center.dy),
      Offset(center.dx + radius, center.dy),
      gridPaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - radius),
      Offset(center.dx, center.dy + radius),
      gridPaint,
    );

    // Gambar elips meridian dan lintang
    final rect45 = Rect.fromCenter(
      center: center,
      width: radius * 2,
      height: radius * 1.414,
    );
    canvas.drawOval(rect45, gridPaint);

    // Gambar indikator sektor yang tercover
    for (final sector in tracker.sectors) {
      if (sector.isCovered) {
        // Tentukan posisi visual sektor pada proyeksi 2D
        final angle = (sector.minAzimuthRad + sector.maxAzimuthRad) / 2.0;
        final zenith = (sector.minZenithRad + sector.maxZenithRad) / 2.0;

        final rProj = radius * sin(zenith) * 0.85;
        final px = center.dx + rProj * cos(angle);
        final py = center.dy - rProj * sin(angle);

        final sectorPaint = Paint()
          ..color = Colors.tealAccent.withValues(alpha: 0.7)
          ..style = PaintingStyle.fill;
        canvas.drawCircle(Offset(px, py), 12, sectorPaint);

        final checkPaint = Paint()
          ..color = Colors.black87
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0;
        canvas.drawCircle(Offset(px, py), 4, checkPaint);
      }
    }

    // Gambar pointer orientasi sensor saat ini
    final ux = currentUx;
    final uy = currentUy;
    final uz = currentUz;

    if (ux != null && uy != null && uz != null) {
      final px = center.dx + radius * ux * 0.9;
      final py = center.dy - radius * uy * 0.9;

      // Efek ukuran dan intensitas berdasarkan uz (arah depan vs belakang bola)
      final isFront = uz >= 0;
      final dotRadius = isFront ? 9.0 : 5.0;

      final pointerPaint = Paint()
        ..color = isFront
            ? Colors.amberAccent
            : Colors.amber.withValues(alpha: 0.4)
        ..style = PaintingStyle.fill;

      final glowPaint = Paint()
        ..color = (isFront ? Colors.amberAccent : Colors.amber).withValues(
          alpha: 0.3,
        )
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);

      canvas.drawCircle(Offset(px, py), dotRadius + 4, glowPaint);
      canvas.drawCircle(Offset(px, py), dotRadius, pointerPaint);
    }
  }

  @override
  bool shouldRepaint(covariant SphereCoveragePainter oldDelegate) => true;
}

/// Layar panduan kalibrasi ellipsoid interaktif dengan bola orientasi 3D.
class CalibrationScreen extends StatefulWidget {
  final MagnetometerService? service;
  final AppDatabase? database;
  final EllipsoidCalibrationService? calibrationService;
  final int minSamples;
  final double bRefMicroT;

  const CalibrationScreen({
    super.key,
    this.service,
    this.database,
    this.calibrationService,
    this.minSamples = 200, // Default 200 untuk rotasi responsif
    this.bRefMicroT = 45.0, // Medan nominal standar (uT)
  });

  @override
  State<CalibrationScreen> createState() => _CalibrationScreenState();
}

class _CalibrationScreenState extends State<CalibrationScreen> {
  late final MagnetometerService _magService;
  late final AppDatabase _database;
  late final EllipsoidCalibrationService _calService;
  final SphereCoverageTracker _tracker = SphereCoverageTracker();

  StreamSubscription<MagnetometerSample>? _subscription;
  final List<List<double>> _recordedPoints = [];
  double _runningSumX = 0.0;
  double _runningSumY = 0.0;
  double _runningSumZ = 0.0;

  double? _currentUx;
  double? _currentUy;
  double? _currentUz;

  bool _isCalibrating = false;
  EllipsoidCalibrationResult? _calibrationResult;
  bool _isSaved = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _magService = widget.service ?? MagnetometerService();
    _database = widget.database ?? AppDatabase();
    _calService = widget.calibrationService ?? EllipsoidCalibrationService();
    _startListening();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    if (widget.database == null) {
      _database.close();
    }
    super.dispose();
  }

  void _startListening() {
    _subscription?.cancel();
    _subscription = _magService.sampleStream.listen((sample) {
      final x = sample.rawXMicroT;
      final y = sample.rawYMicroT;
      final z = sample.rawZMicroT;

      _recordedPoints.add([x, y, z]);
      _runningSumX += x;
      _runningSumY += y;
      _runningSumZ += z;

      // Estimasi pusat hard-iron dari OS atau running mean sampel
      double cx = sample.biasXMicroT;
      double cy = sample.biasYMicroT;
      double cz = sample.biasZMicroT;

      final n = _recordedPoints.length;
      if (cx == 0.0 && cy == 0.0 && cz == 0.0 && n >= 20) {
        cx = _runningSumX / n;
        cy = _runningSumY / n;
        cz = _runningSumZ / n;
      }

      final dx = x - cx;
      final dy = y - cy;
      final dz = z - cz;
      final norm = sqrt(dx * dx + dy * dy + dz * dz);

      if (norm > 1e-3) {
        _tracker.addSample(x, y, z, centerX: cx, centerY: cy, centerZ: cz);

        setState(() {
          _currentUx = dx / norm;
          _currentUy = dy / norm;
          _currentUz = dz / norm;
        });
      }
    });
  }

  void _resetCalibration() {
    setState(() {
      _recordedPoints.clear();
      _runningSumX = 0.0;
      _runningSumY = 0.0;
      _runningSumZ = 0.0;
      _tracker.reset();
      _calibrationResult = null;
      _isSaved = false;
      _errorMessage = null;
    });
  }

  Future<void> _runCalibration() async {
    if (_recordedPoints.length < 10) return;

    setState(() {
      _isCalibrating = true;
      _errorMessage = null;
    });

    try {
      final res = _calService.fitEllipsoidRobust(
        pointsMicroT: _recordedPoints,
        bRefMicroT: widget.bRefMicroT,
      );

      setState(() {
        _isCalibrating = false;
        _calibrationResult = res;
      });
    } catch (e) {
      setState(() {
        _isCalibrating = false;
        _errorMessage = 'Gagal menghitung kalibrasi: $e';
      });
    }
  }

  Future<void> _saveCalibration() async {
    final res = _calibrationResult;
    if (res == null) return;

    try {
      const deviceId = 'default-device';
      // Pastikan device record ada
      await _database.insertDevice(
        DevicesCompanion.insert(
          id: deviceId,
          model: 'Android Device',
          androidVersion: 'Current',
          magnetometerChip: 'Magnetometer',
        ),
      );

      await _calService.saveCalibrationProfile(
        database: _database,
        deviceId: deviceId,
        result: res,
      );

      setState(() => _isSaved = true);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Profil kalibrasi berhasil disimpan (Residu: ${res.residualNt.toStringAsFixed(1)} nT)',
            ),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      setState(() {
        _errorMessage = 'Gagal menyimpan profil kalibrasi: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final coverage = _tracker.coveragePercentage;
    final coveredCount = _tracker.coveredSectorCount;
    final totalCount = _tracker.totalSectorCount;
    final sampleCount = _recordedPoints.length;
    final isReadyToCalibrate =
        coverage >= 45.0 && sampleCount >= widget.minSamples;

    return Scaffold(
      drawer: AppDrawer(
        current: AppDrawerPage.kalibrasi,
        database: _database,
        service: _magService,
      ),
      appBar: AppHeader(
        title: 'Kalibrasi Angka 8',
        subtitle: 'Koreksi Distorsi Ellipsoid',
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Reset Sampel',
            onPressed: _resetCalibration,
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Kartu utama Figma: lingkaran hitam + infinity lime.
            AppCard(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    height: 190,
                    decoration: BoxDecoration(
                      color: AppColors.black,
                      borderRadius: BorderRadius.circular(
                        AppRadius.card * 0.75,
                      ),
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        CustomPaint(
                          size: const Size(150, 150),
                          painter: _InfinityOrbitPainter(),
                        ),
                        const Text(
                          '∞',
                          style: TextStyle(
                            color: AppColors.lime,
                            fontSize: 58,
                            fontWeight: FontWeight.w300,
                            height: 1,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Putar HP Pola Angka 8',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Gerakkan perangkat perlahan membentuk angka delapan di udara '
                    'selama 10 detik agar sensor membaca seluruh kuadran 3D.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          'Cakupan Sampel Vektor ${coverage.toStringAsFixed(0)}%'
                          '${_coverageQuality(coverage).isEmpty ? '' : ' (${_coverageQuality(coverage)})'}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 12.5,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                      Text(
                        '$coveredCount/$totalCount',
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: (coverage / 100.0).clamp(0.0, 1.0),
                    backgroundColor: AppColors.cardBorder,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      AppColors.lime,
                    ),
                    minHeight: 10,
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            Row(
              children: [
                Expanded(
                  child: _buildCalibrationMiniCard(
                    title:
                        'Residual Error RMS ${_formatResidualMicroT(_calibrationResult?.residualNt)} µT',
                    subtitle: 'Presisi',
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildCalibrationMiniCard(
                    title: _calibrationResult == null
                        ? 'Kualitas Fitting Belum Tersedia'
                        : 'Kualitas Fitting Optimal (Layak)',
                    subtitle: _calibrationResult == null
                        ? 'Menunggu kalibrasi'
                        : '3x3 Matrix',
                    highlight: _calibrationResult != null,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            if (_errorMessage != null)
              Container(
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: Colors.red.shade100,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _errorMessage!,
                  style: TextStyle(color: Colors.red.shade900),
                ),
              ),

            if (_recordedPoints.isNotEmpty) ...[
              AppCard(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    const Text(
                      'Cakupan Orientasi 3D',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Center(
                      child: SizedBox(
                        width: 200,
                        height: 200,
                        child: CustomPaint(
                          painter: SphereCoveragePainter(
                            tracker: _tracker,
                            currentUx: _currentUx,
                            currentUy: _currentUy,
                            currentUz: _currentUz,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],

            // Tombol lime besar Figma. Saat hasil siap, menerapkan/menyimpan matriks.
            ElevatedButton.icon(
              icon: _isCalibrating
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.auto_fix_high_outlined),
              label: Text(
                _isCalibrating
                    ? 'Menghitung Kalibrasi...'
                    : 'Terapkan Matriks Koreksi',
              ),
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 17),
                minimumSize: const Size.fromHeight(56),
              ),
              onPressed: _isCalibrating
                  ? null
                  : (_calibrationResult == null
                        ? (isReadyToCalibrate ? _runCalibration : null)
                        : (_isSaved ? null : _saveCalibration)),
            ),
            if (_calibrationResult == null && !isReadyToCalibrate) ...[
              const SizedBox(height: 6),
              const Text(
                'Sampel / Cakupan Belum Cukup',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
              ),
            ],

            // Kartu bawah Figma + rincian kalibrasi existing.
            if (_calibrationResult != null) ...[
              const SizedBox(height: 12),
              AppCard(
                color: AppColors.limePill,
                borderColor: AppColors.limeDark.withValues(alpha: 0.25),
                padding: const EdgeInsets.all(14),
                child: const Row(
                  children: [
                    Icon(
                      Icons.check_circle,
                      size: 20,
                      color: AppColors.limeDark,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '✓ Koreksi Hard & Soft Iron Siap — 3x3 Matrix',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          color: AppColors.limeDark,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // Hasil Kalibrasi
            if (_calibrationResult != null) ...[
              const SizedBox(height: 16),
              Card(
                color: Colors.teal.shade50,
                shape: RoundedRectangleBorder(
                  side: BorderSide(color: Colors.teal.shade300),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Hasil Kalibrasi Ellipsoid',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Colors.teal,
                        ),
                      ),
                      const Divider(),
                      _buildMetricRow(
                        'Residu Kalibrasi (RMSE):',
                        '${_calibrationResult!.residualNt.toStringAsFixed(1)} nT',
                      ),
                      _buildMetricRow(
                        'Simpangan Baku Sebelum:',
                        '${_calibrationResult!.stdBeforeNt.toStringAsFixed(1)} nT',
                      ),
                      _buildMetricRow(
                        'Simpangan Baku Sesudah:',
                        '${_calibrationResult!.stdAfterNt.toStringAsFixed(1)} nT',
                      ),
                      _buildMetricRow(
                        'Hard Iron Offset b:',
                        '[${_calibrationResult!.offsetMicroT.map((v) => v.toStringAsFixed(1)).join(', ')}] µT',
                      ),
                      _buildMetricRow(
                        'Inlier Digunakan:',
                        '${_calibrationResult!.inlierCount} titik',
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          icon: Icon(
                            _isSaved ? Icons.check : Icons.save_outlined,
                          ),
                          label: Text(
                            _isSaved
                                ? 'Tersimpan di Profil HP ✓'
                                : 'Simpan Profil Kalibrasi ke Database',
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _isSaved
                                ? Colors.green
                                : Colors.teal.shade700,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: _isSaved ? null : _saveCalibration,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      bottomNavigationBar: AppBottomNav(
        current: AppNavTab.menu,
        database: _database,
        service: _magService,
      ),
    );
  }

  Widget _buildCalibrationMiniCard({
    required String title,
    required String subtitle,
    bool highlight = false,
  }) {
    return AppCard(
      color: highlight ? AppColors.limePill : AppColors.card,
      borderColor: highlight
          ? AppColors.limeDark.withValues(alpha: 0.25)
          : AppColors.cardBorder,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: highlight ? AppColors.limeDark : AppColors.textPrimary,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            subtitle,
            style: const TextStyle(
              fontSize: 10.5,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  String _coverageQuality(double coverage) {
    if (coverage >= 88.0) return 'Sangat Baik';
    if (coverage >= 70.0) return 'Baik';
    if (coverage >= 45.0) return 'Cukup';
    return 'Perlu diisi';
  }

  String _formatResidualMicroT(double? residualNt) {
    if (residualNt == null) return '—';
    return (residualNt / 1000.0).toStringAsFixed(3);
  }

  Widget _buildMetricRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 13)),
          Text(
            value,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }
}

/// Orbit kecil di belakang ikon infinity kartu kalibrasi.
class _InfinityOrbitPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = min(size.width, size.height) / 2 - 4;
    final paint = Paint()
      ..color = AppColors.lime.withValues(alpha: 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;

    canvas.drawCircle(center, radius, paint);
    canvas.drawCircle(center, radius * 0.58, paint);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius * 0.82),
      0.4,
      pi * 0.9,
      false,
      paint,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius * 0.82),
      pi + 0.4,
      pi * 0.9,
      false,
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
