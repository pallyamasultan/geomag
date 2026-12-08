import 'dart:async';
import 'dart:math';

import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';

import '../database/app_database.dart';
import '../models/magnetometer_sample.dart';
import '../services/allan_deviation_service.dart';
import '../services/magnetometer_service.dart';
import '../theme/app_colors.dart';
import '../widgets/app_bottom_nav.dart';
import '../widgets/app_card.dart';
import '../widgets/app_drawer.dart';
import '../widgets/app_header.dart';

/// Layar untuk menguji lantai noise magnetometer HP diam dan menghitung Allan deviation.
class NoiseTestScreen extends StatefulWidget {
  final MagnetometerService? service;
  final AppDatabase? database;
  final int testDurationSeconds;

  const NoiseTestScreen({
    super.key,
    this.service,
    this.database,
    this.testDurationSeconds =
        30, // Default 30 detik untuk pengujian interaktif cepat
  });

  @override
  State<NoiseTestScreen> createState() => _NoiseTestScreenState();
}

class _NoiseTestScreenState extends State<NoiseTestScreen> {
  late final MagnetometerService _magnetometerService;
  late final AppDatabase _database;
  final AllanDeviationService _allanService = AllanDeviationService();

  StreamSubscription<MagnetometerSample>? _subscription;
  Timer? _countdownTimer;

  bool _isRunning = false;
  int _remainingSeconds = 0;
  final List<double> _totalFieldNtList = [];

  AllanDeviationResult? _result;
  String? _statusMessage;
  bool _isSaved = false;

  @override
  void initState() {
    super.initState();
    _magnetometerService = widget.service ?? MagnetometerService();
    _database = widget.database ?? AppDatabase();
    _remainingSeconds = widget.testDurationSeconds;
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _subscription?.cancel();
    if (widget.database == null) {
      _database.close();
    }
    super.dispose();
  }

  void _startNoiseTest() {
    setState(() {
      _isRunning = true;
      _isSaved = false;
      _result = null;
      _statusMessage = null;
      _totalFieldNtList.clear();
      _remainingSeconds = widget.testDurationSeconds;
    });

    _subscription?.cancel();
    _subscription = _magnetometerService.sampleStream.listen((sample) {
      _totalFieldNtList.add(sample.totalFieldNt);
    });

    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_remainingSeconds > 1) {
        setState(() {
          _remainingSeconds--;
        });
      } else {
        _finishNoiseTest();
      }
    });
  }

  void _finishNoiseTest() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _subscription?.cancel();
    _subscription = null;

    if (_totalFieldNtList.length < 9) {
      setState(() {
        _isRunning = false;
        _statusMessage = 'Sampel tidak cukup untuk menghitung Allan deviation';
      });
      return;
    }

    try {
      final rateHz = _totalFieldNtList.length / widget.testDurationSeconds;
      final res = _allanService.computeAllanDeviation(
        values: _totalFieldNtList,
        rateHz: rateHz,
      );

      setState(() {
        _isRunning = false;
        _result = res;
        _statusMessage = 'Uji lantai noise selesai';
      });
    } catch (e) {
      setState(() {
        _isRunning = false;
        _statusMessage = 'Error menghitung Allan deviation: $e';
      });
    }
  }

  Future<void> _saveToDeviceProfile() async {
    final res = _result;
    if (res == null) return;

    try {
      const deviceId = 'default-device';
      await _database.insertDevice(
        DevicesCompanion(
          id: const Value(deviceId),
          model: const Value('Android Device'),
          androidVersion: const Value('Current'),
          magnetometerChip: const Value('Magnetometer'),
          noiseFloorNt: Value(res.noiseFloor),
        ),
      );

      setState(() => _isSaved = true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Lantai noise ${res.noiseFloor.toStringAsFixed(1)} nT berhasil disimpan ke profil HP',
            ),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal menyimpan ke database: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = widget.testDurationSeconds > 0
        ? (widget.testDurationSeconds - _remainingSeconds) /
              widget.testDurationSeconds
        : 0.0;

    return Scaffold(
      drawer: AppDrawer(
        current: AppDrawerPage.noise,
        database: _database,
        service: _magnetometerService,
      ),
      appBar: const AppHeader(
        title: 'Uji Kestabilan (Noise)',
        subtitle: 'Evaluasi Noise Floor',
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildInstructionCard(theme),
            const SizedBox(height: 16),
            if (_isRunning) _buildRunningCard(theme, progress),
            if (_statusMessage != null && !_isRunning)
              Card(
                color: theme.colorScheme.primaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    _statusMessage!,
                    style: TextStyle(
                      color: theme.colorScheme.onPrimaryContainer,
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _isRunning ? null : _startNoiseTest,
                icon: Icon(
                  _isRunning ? Icons.hourglass_top : Icons.play_arrow,
                  size: 18,
                  color: _isRunning ? AppColors.textSecondary : AppColors.lime,
                ),
                label: Text(
                  _isRunning
                      ? 'Merekam Diam (${_remainingSeconds}s)...'
                      : '▶ Mulai Uji Noise Baru (${widget.testDurationSeconds} Detik)',
                ),
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 17),
                  minimumSize: const Size.fromHeight(56),
                  backgroundColor: AppColors.black,
                  foregroundColor: AppColors.lime,
                ),
              ),
            ),
            const SizedBox(height: 16),
            _buildResultCard(theme, _result),
          ],
        ),
      ),
      bottomNavigationBar: AppBottomNav(
        current: AppNavTab.menu,
        database: _database,
        service: _magnetometerService,
      ),
    );
  }

  Widget _buildInstructionCard(ThemeData theme) {
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.info_outline, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Text('Protokol Uji Noise', style: theme.textTheme.titleMedium),
            ],
          ),
          const Divider(),
          const Text(
            '1. Letakkan HP diam di atas permukaan non-magnetik (meja kayu/lantai).\n'
            '2. Jauhkan dari benda logam, charger, kabel listrik, dan laptop.\n'
            '3. Jangan sentuh atau gerakkan HP selama perekaman berlangsung.\n'
            '4. Aplikasi akan menghitung Allan Deviation untuk mengukur batas bawah noise instrumen.',
          ),
        ],
      ),
    );
  }

  Widget _buildRunningCard(ThemeData theme, double progress) {
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Text(
            'Perekaman Diam Sedang Berjalan',
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(value: progress),
          const SizedBox(height: 12),
          Text(
            'Sisa Waktu: $_remainingSeconds detik',
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.bold,
              color: theme.colorScheme.primary,
            ),
          ),
          Text('Sampel terkumpul: ${_totalFieldNtList.length}'),
        ],
      ),
    );
  }

  Widget _buildResultCard(ThemeData theme, AllanDeviationResult? res) {
    final hasSamples = _totalFieldNtList.isNotEmpty;
    final sigmaMicroT = hasSamples ? _centeredSigmaNt() / 1000.0 : null;
    final rmsNt = hasSamples ? _centeredRmsNt() : null;
    final passed = sigmaMicroT != null && sigmaMicroT < 0.15;
    final sampleCount = _totalFieldNtList.length;
    final histogram = _noiseHistogram();

    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Hasil Uji Diam ${widget.testDurationSeconds} Detik',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: passed ? AppColors.limePill : AppColors.cardBorder,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
                child: Text(
                  passed ? 'Lulus Standar' : 'Belum Ada Hasil',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: passed
                        ? AppColors.limeDark
                        : AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _buildNoiseMetric(
                  label: 'Standar Deviasi (σ)',
                  value: sigmaMicroT?.toStringAsFixed(3) ?? '—',
                  unit: 'µT',
                  subtitle: 'Batas < 0.15',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildNoiseMetric(
                  label: 'White Noise Floor',
                  value: '—',
                  unit: 'nT/√Hz',
                  subtitle: 'Presisi',
                  highlight: res != null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.black,
              borderRadius: BorderRadius.circular(AppRadius.small),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Distribusi Noise ($sampleCount Sampel)',
                        style: const TextStyle(
                          color: AppColors.textOnBlack,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    Text(
                      rmsNt == null
                          ? 'RMS —'
                          : 'RMS ${rmsNt.toStringAsFixed(1)} nT',
                      style: const TextStyle(
                        color: AppColors.lime,
                        fontWeight: FontWeight.w700,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  rmsNt != null && rmsNt < 15.0
                      ? 'RMS < 15 nT'
                      : 'Ambang Figma RMS < 15 nT',
                  style: const TextStyle(
                    color: AppColors.textOnBlackMuted,
                    fontSize: 10.5,
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 150,
                  child: CustomPaint(
                    painter: _NoiseDistributionPainter(histogram),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (res != null) ...[
            _kvSimple(
              'Lantai Noise Terukur (Allan)',
              '${res.noiseFloor.toStringAsFixed(1)} nT',
            ),
            _kvSimple(
              'Waktu integrasi optimal (tau)',
              '${res.optimalTauSeconds.toStringAsFixed(2)} detik',
            ),
            _kvSimple(
              'Titik kurva Allan dievaluasi',
              '${res.tauSeconds.length}',
            ),
          ] else
            const Text(
              'Data belum ada. Jalankan uji noise diam 60 detik untuk melihat hasil.',
              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
            ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _isSaved || res == null ? null : _saveToDeviceProfile,
              icon: Icon(_isSaved ? Icons.check : Icons.save),
              label: Text(
                _isSaved
                    ? 'Tersimpan di Profil HP ✓'
                    : 'Simpan Lantai Noise ke Profil HP',
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoiseMetric({
    required String label,
    required String value,
    required String unit,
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
            label,
            style: const TextStyle(
              fontSize: 11,
              color: AppColors.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    value,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 3),
              Text(
                unit,
                style: const TextStyle(
                  fontSize: 10,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: const TextStyle(
              fontSize: 10,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _kvSimple(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(child: Text(label, style: const TextStyle(fontSize: 12))),
          Text(
            value,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  double _mean() {
    if (_totalFieldNtList.isEmpty) return 0.0;
    return _totalFieldNtList.reduce((a, b) => a + b) / _totalFieldNtList.length;
  }

  double _centeredSigmaNt() {
    if (_totalFieldNtList.length < 2) return 0.0;
    final mean = _mean();
    var sumSq = 0.0;
    for (final v in _totalFieldNtList) {
      final d = v - mean;
      sumSq += d * d;
    }
    return sqrt(sumSq / (_totalFieldNtList.length - 1));
  }

  double _centeredRmsNt() {
    if (_totalFieldNtList.isEmpty) return 0.0;
    final mean = _mean();
    var sumSq = 0.0;
    for (final v in _totalFieldNtList) {
      final d = v - mean;
      sumSq += d * d;
    }
    return sqrt(sumSq / _totalFieldNtList.length);
  }

  List<double> _noiseHistogram({int binCount = 28}) {
    if (_totalFieldNtList.isEmpty) return [];
    if (_totalFieldNtList.length == 1) return [1.0];

    final mean = _mean();
    final centered = _totalFieldNtList.map((v) => v - mean).toList();
    var minVal = centered.reduce(min);
    var maxVal = centered.reduce(max);
    if ((maxVal - minVal).abs() < 1e-9) {
      minVal -= 0.5;
      maxVal += 0.5;
    }

    final counts = List<int>.filled(binCount, 0);
    final span = maxVal - minVal;
    for (final v in centered) {
      var idx = (((v - minVal) / span) * (binCount - 1)).floor();
      idx = idx.clamp(0, binCount - 1);
      counts[idx]++;
    }

    final maxCount = counts.reduce(max).toDouble();
    if (maxCount == 0.0) return List<double>.filled(binCount, 0.0);
    return counts.map((c) => c / maxCount).toList();
  }
}

class _NoiseDistributionPainter extends CustomPainter {
  final List<double> bins;

  const _NoiseDistributionPainter(this.bins);

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.10)
      ..strokeWidth = 1;
    for (var i = 1; i < 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    if (bins.isEmpty) return;

    final barWidth = size.width / bins.length;
    final gap = (barWidth * 0.22).clamp(1.0, 3.0);
    final limePaint = Paint()..color = AppColors.lime;
    final mutedPaint = Paint()..color = Colors.white.withValues(alpha: 0.30);

    for (var i = 0; i < bins.length; i++) {
      final normalized = bins[i].clamp(0.0, 1.0);
      final barHeight = (size.height - 8) * normalized;
      final left = i * barWidth + gap / 2;
      final width = (barWidth - gap).clamp(1.0, barWidth);
      final top = size.height - barHeight;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, top, width, barHeight),
          const Radius.circular(2),
        ),
        i.isEven ? limePaint : mutedPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _NoiseDistributionPainter oldDelegate) {
    return oldDelegate.bins != bins;
  }
}
