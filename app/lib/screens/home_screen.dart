import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../app_route_observer.dart';
import '../database/app_database.dart';
import '../models/magnetometer_sample.dart';
import '../models/sensor_info.dart';
import '../services/ellipsoid_calibration_service.dart';
import '../services/igrf_service.dart';
import '../services/location_service.dart';
import '../services/magnetometer_service.dart';
import '../services/recording_session_service.dart';
import '../theme/app_theme.dart';
import '../widgets/analog_gauge_widget.dart';
import '../widgets/app_bottom_nav.dart';
import '../widgets/app_card.dart';
import '../widgets/app_drawer.dart';
import '../widgets/app_header.dart';
import '../widgets/live_waveform_chart.dart';

/// Beranda GeoMag (Figma frame 2:379): Fluks Magnetik, Fluktuasi Real-Time,
/// tiga kartu sumbu, status sensor. Logika perekaman tidak diubah — hanya
/// tampilan.
class HomeScreen extends StatefulWidget {
  final MagnetometerService? service;
  final AppDatabase? database;
  final LocationService? locationService;
  final IIgrfService? igrfService;

  const HomeScreen({
    super.key,
    this.service,
    this.database,
    this.locationService,
    this.igrfService,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with RouteAware {
  late final MagnetometerService _magnetometerService;
  late final AppDatabase _database;
  late final RecordingSessionService _recordingSessionService;
  late final LocationService _locationService;
  late final IIgrfService _igrfService;

  SensorInfo? _sensorInfo;
  MagnetometerSample? _lastSample;
  EllipsoidCalibrationResult? _activeCalibration;
  StreamSubscription<MagnetometerSample>? _subscription;
  bool _isRecording = false;
  String? _errorMessage;
  String? _exportedFilePath;
  DateTime? _recordingStartTime;
  Timer? _durationTimer;
  Duration _recordingDuration = Duration.zero;

  /// Baseline F_IGRF pada lokasi GPS saat ini (nT). Null bila belum tersedia.
  double? _igrfBaselineNt;

  /// ΔT live = medan terkalibrasi - F_IGRF (nT).
  double? _liveDeltaTNt;

  /// Alasan ΔT belum tersedia, ditampilkan di badge gauge.
  String? _deltaTStatus = 'Mencari GPS…';

  bool _isLoadingIgrfBaseline = false;

  // Riwayat data gelombang untuk grafik real-time bergulir
  final List<double> _waveformHistory = [];

  // Statistik running
  int _displaySampleCount = 0;
  double _sumTotalFieldMicroT = 0.0;
  double _sumTotalFieldSqMicroT = 0.0;

  @override
  void initState() {
    super.initState();
    _magnetometerService = widget.service ?? MagnetometerService();
    _database = widget.database ?? AppDatabase();
    _recordingSessionService = RecordingSessionService(database: _database);
    _locationService = widget.locationService ?? LocationService();
    _igrfService = widget.igrfService ?? const IgrfService();
    // Stream sensor harus aktif sejak Beranda dibuka, bukan hanya saat rekam.
    _startSensorStream();
    _loadSensorInfo();
    _loadActiveCalibration();
    _loadIgrfBaseline();
  }

  /// Berlangganan stream magnetometer untuk tampilan live Beranda.
  void _startSensorStream() {
    _subscription?.cancel();
    _subscription = _magnetometerService.sampleStream.listen(
      _onLiveSample,
      onError: (error) {
        if (!mounted) return;
        setState(() {
          _errorMessage = 'Error sensor: $error';
        });
      },
    );
  }

  /// Update data live. Statistik perekaman hanya dihitung saat merekam.
  void _onLiveSample(MagnetometerSample sample) {
    if (!mounted) return;

    final currentNt = _calculateCalibratedNt(sample);
    final currentMicroT = currentNt / 1000.0;

    if (_isRecording) {
      _displaySampleCount++;
      _sumTotalFieldMicroT += currentMicroT;
      _sumTotalFieldSqMicroT += currentMicroT * currentMicroT;
    }

    _waveformHistory.add(currentNt);
    if (_waveformHistory.length > 80) {
      _waveformHistory.removeAt(0);
    }

    final baseline = _igrfBaselineNt;
    setState(() {
      _lastSample = sample;
      _liveDeltaTNt = baseline == null ? null : currentNt - baseline;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<dynamic>) {
      appRouteObserver.subscribe(this, route);
    }
  }

  /// Dipanggil saat kembali ke Beranda (mis. selesai Kalibrasi Angka 8).
  @override
  void didPopNext() {
    _loadActiveCalibration();
    _loadSensorInfo();
    // Coba lagi baseline IGRF kalau sebelumnya gagal (mis. izin GPS baru
    // diberikan dari pengaturan).
    if (_igrfBaselineNt == null) {
      _loadIgrfBaseline();
    }
  }

  Future<void> _loadActiveCalibration() async {
    try {
      final profile = await _database.getLatestCalibrationProfile(
        'default-device',
      );
      if (profile != null && mounted) {
        final elements = profile.matrixA
            .split(',')
            .map((s) => double.parse(s.trim()))
            .toList();
        setState(() {
          _activeCalibration = EllipsoidCalibrationResult(
            offsetMicroT: [
              profile.hardIronBxMicroT,
              profile.hardIronByMicroT,
              profile.hardIronBzMicroT,
            ],
            matrixA: elements,
            residualNt: profile.residualNt,
            stdBeforeNt: 0.0,
            stdAfterNt: 0.0,
            inlierCount: 0,
          );
        });
      }
    } catch (_) {
      // Abaikan jika belum ada profil kalibrasi
    }
  }

  /// Menghitung baseline F_IGRF dari GPS aktual, lalu ΔT live =
  /// medan terkalibrasi − F_IGRF. Kalau GPS/izin belum tersedia, alasan
  /// disimpan di [_deltaTStatus] supaya badge tidak diam-diam "—".
  Future<void> _loadIgrfBaseline() async {
    if (_isLoadingIgrfBaseline) return;
    setState(() {
      _isLoadingIgrfBaseline = true;
      _deltaTStatus = 'Mencari GPS…';
    });

    try {
      final coords = await _locationService.getCurrentCoordinates();
      if (coords == null) {
        if (!mounted) return;
        setState(() {
          _isLoadingIgrfBaseline = false;
          _deltaTStatus = 'Titik GPS belum tersedia';
        });
        return;
      }

      final igrf = _igrfService.calculate(
        latitudeDeg: coords.latitude,
        longitudeDeg: coords.longitude,
        date: DateTime.now(),
      );

      if (!mounted) return;
      setState(() {
        _igrfBaselineNt = igrf.fTotalNt;
        _isLoadingIgrfBaseline = false;
        _deltaTStatus = null;
        final sample = _lastSample;
        if (sample != null) {
          _liveDeltaTNt = _calculateCalibratedNt(sample) - igrf.fTotalNt;
        }
      });
    } on LocationServiceDisabledException {
      _setDeltaTUnavailable('GPS nonaktif — aktifkan lokasi untuk ΔT');
    } on LocationPermissionPermanentlyDeniedException {
      _setDeltaTUnavailable('Izin lokasi ditolak permanen');
    } on LocationPermissionDeniedException {
      _setDeltaTUnavailable('Izin lokasi diperlukan untuk ΔT');
    } catch (_) {
      _setDeltaTUnavailable('Baseline IGRF gagal dihitung');
    }
  }

  void _setDeltaTUnavailable(String reason) {
    if (!mounted) return;
    setState(() {
      _isLoadingIgrfBaseline = false;
      _igrfBaselineNt = null;
      _liveDeltaTNt = null;
      _deltaTStatus = reason;
    });
  }

  double _calculateCalibratedNt(MagnetometerSample sample) {
    if (_activeCalibration != null) {
      return _activeCalibration!.calibratedTotalFieldNt(
        sample.rawXMicroT,
        sample.rawYMicroT,
        sample.rawZMicroT,
      );
    }
    return sample.calibratedTotalFieldNt;
  }

  /// Komponen Bx/By/Bz terkoreksi. Memakai profil kalibrasi aktif kalau ada,
  /// supaya kartu sumbu konsisten dengan gauge setelah Kalibrasi Angka 8.
  List<double> _calibratedComponents(MagnetometerSample sample) {
    final calibration = _activeCalibration;
    if (calibration != null) {
      return calibration.applyCorrection(
        sample.rawXMicroT,
        sample.rawYMicroT,
        sample.rawZMicroT,
      );
    }
    return [
      sample.calibratedXMicroT,
      sample.calibratedYMicroT,
      sample.calibratedZMicroT,
    ];
  }

  @override
  void dispose() {
    appRouteObserver.unsubscribe(this);
    _durationTimer?.cancel();
    _subscription?.cancel();
    if (widget.database == null) {
      _database.close();
    }
    super.dispose();
  }

  Future<void> _loadSensorInfo() async {
    try {
      final info = await _magnetometerService.getSensorInfo();
      if (mounted) setState(() => _sensorInfo = info);
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = 'Gagal membaca info sensor: $e');
      }
    }
  }

  Future<void> _startRecording() async {
    _magnetometerService.resetStats();
    _displaySampleCount = 0;
    _sumTotalFieldMicroT = 0.0;
    _sumTotalFieldSqMicroT = 0.0;
    _waveformHistory.clear();
    _recordingStartTime = DateTime.now();
    _recordingDuration = Duration.zero;
    _exportedFilePath = null;

    _durationTimer?.cancel();
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_recordingStartTime != null && mounted) {
        setState(() {
          _recordingDuration = DateTime.now().difference(_recordingStartTime!);
        });
      }
    });

    // Sesi rekam memakai listener internal sendiri; data UI tetap dari
    // subscription live di initState supaya angka tidak dobel.
    await _recordingSessionService.startSession(
      sampleStream: _magnetometerService.sampleStream,
    );

    setState(() {
      _isRecording = true;
      _errorMessage = null;
    });
  }

  Future<void> _stopRecording() async {
    _durationTimer?.cancel();
    _durationTimer = null;
    // Jangan hentikan subscription live: gauge & waveform harus tetap
    // menampilkan data sensor setelah perekaman selesai.
    setState(() => _isRecording = false);
    await _recordingSessionService.stopSession();
  }

  Future<void> _exportCsv() async {
    try {
      final outputDir = await getApplicationDocumentsDirectory();
      final file = await _recordingSessionService.exportCurrentStationToCsv(
        outputDir,
      );
      if (mounted) {
        setState(() => _exportedFilePath = file.path);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('CSV berhasil diekspor: ${file.path}'),
            backgroundColor: Colors.green,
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

  /// Simpangan baku total field (mikroTesla).
  double get _stdDevMicroT {
    if (_displaySampleCount < 2) return 0.0;
    final n = _displaySampleCount.toDouble();
    final mean = _sumTotalFieldMicroT / n;
    final variance = (_sumTotalFieldSqMicroT / n) - (mean * mean);
    return variance > 0.0 ? (variance > 1e-12 ? _sqrt(variance) : 0.0) : 0.0;
  }

  double _sqrt(double v) {
    if (v <= 0.0) return 0.0;
    var x = v;
    for (var i = 0; i < 15; i++) {
      x = 0.5 * (x + v / x);
    }
    return x;
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  // ── Build ──────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final currentFieldNt = _lastSample != null
        ? _calculateCalibratedNt(_lastSample!)
        : 0.0;
    final components = _lastSample != null
        ? _calibratedComponents(_lastSample!)
        : null;

    return Scaffold(
      drawer: AppDrawer(
        current: AppDrawerPage.beranda,
        database: _database,
        service: _magnetometerService,
      ),
      appBar: AppHeader(
        title: 'GeoMag',
        action: AppHeaderActionButton(
          label: _isRecording ? 'Berhenti' : 'Catat Titik',
          icon: _isRecording ? Icons.stop : Icons.add,
          onPressed: _isRecording ? _stopRecording : _startRecording,
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── Kartu Fluks Magnetik ────────────────────────────────
            if (_lastSample == null)
              AppCard(
                child: Column(
                  children: [
                    const Icon(
                      Icons.sensors_off_outlined,
                      color: AppColors.textSecondary,
                      size: 32,
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Fluks Magnetik',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Menunggu data sensor magnetik...',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              )
            else
              AnalogGaugeWidget(
                valueNt: currentFieldNt,
                deltaTNt: _liveDeltaTNt,
                deltaTUnavailableReason: _liveDeltaTNt == null
                    ? _deltaTStatus
                    : null,
                baselineLabel: _igrfBaselineNt == null
                    ? 'Baseline IGRF-14'
                    : 'Baseline IGRF-14 Aktif',
              ),
            const SizedBox(height: 12),

            // ── Kartu Fluktuasi Real-Time (kartu hitam) ─────────────
            LiveWaveformChart(historyNt: List<double>.from(_waveformHistory)),
            const SizedBox(height: 12),

            // Pesan Error jika terjadi kendala
            if (_errorMessage != null) ...[
              AppCard(
                color: const Color(0xFFFFF1E2),
                borderColor: AppColors.warningOrange,
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      color: AppColors.warningOrange,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: const TextStyle(
                          color: AppColors.warningOrange,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],

            // Feedback Ekspor CSV
            if (_exportedFilePath != null) ...[
              AppCard(
                color: AppColors.limePill,
                borderColor: AppColors.limeDark,
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    const Icon(
                      Icons.check_circle,
                      color: AppColors.limeDark,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'File CSV tersimpan:\n$_exportedFilePath',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],

            // ── Tiga kartu sumbu ────────────────────────────────────
            Row(
              children: [
                Expanded(
                  child: _buildAxisCard(
                    component: 'Bx',
                    subtitle: 'Utara',
                    valueMicroT: components?[0],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildAxisCard(
                    component: 'By',
                    subtitle: 'Timur',
                    valueMicroT: components?[1],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildAxisCard(
                    component: 'Bz',
                    subtitle: 'Vertikal',
                    valueMicroT: components?[2],
                    highlight: true, // Bz highlight lime
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // ── Status sensor ───────────────────────────────────────
            _buildStatusCard(),
            const SizedBox(height: 12),

            // ── Statistik perekaman (tambahan, hanya saat ada data) ─
            if (_lastSample != null && _displaySampleCount > 0) ...[
              _buildStatsCard(),
              const SizedBox(height: 12),
              if (!_isRecording && _displaySampleCount > 0)
                ElevatedButton.icon(
                  onPressed: _exportCsv,
                  icon: const Icon(Icons.file_download),
                  label: const Text('Ekspor Data Stasiun ke CSV'),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              const SizedBox(height: 12),
            ],

            if (_isRecording) ...[
              Center(
                child: Text(
                  'Sedang merekam… ${_formatDuration(_recordingDuration)}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],

            const SizedBox(height: 16),
          ],
        ),
      ),
      bottomNavigationBar: AppBottomNav(
        current: AppNavTab.beranda,
        database: _database,
        service: _magnetometerService,
      ),
    );
  }

  Widget _buildAxisCard({
    required String component,
    required String subtitle,
    required double? valueMicroT,
    bool highlight = false,
  }) {
    final numberColor = highlight ? AppColors.limeDark : AppColors.textPrimary;
    return AppCard(
      color: highlight ? AppColors.lime : AppColors.card,
      borderColor: highlight
          ? AppColors.limeDark.withValues(alpha: 0.35)
          : AppColors.cardBorder,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                component,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: numberColor,
                ),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: highlight
                        ? AppColors.limeDarker
                        : AppColors.textSecondary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            valueMicroT == null ? '—' : _formatSigned(valueMicroT),
            style: AppTypography.number(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: numberColor,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'µT',
            style: TextStyle(
              fontSize: 11,
              color: highlight ? AppColors.limeDarker : AppColors.textSecondary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  static String _formatSigned(double value) {
    final s = value.abs().toStringAsFixed(1);
    return value >= 0 ? '+$s' : '-$s';
  }

  Widget _buildStatusCard() {
    final info = _sensorInfo;
    final sensorActive = info?.available == true || _lastSample != null;
    final calibrated =
        _activeCalibration != null ||
        info?.isUncalibrated == false ||
        _lastSample?.isUncalibrated == false;
    final resolutionMicroT = info?.resolutionMicroT;
    final latencyMs = info?.minDelayUs == null
        ? null
        : info!.minDelayUs! / 1000.0;

    final detailParts = <String>[
      resolutionMicroT == null
          ? '— µT'
          : '${resolutionMicroT.toStringAsFixed(4)} µT',
      latencyMs == null
          ? '— ms'
          : '< ${latencyMs.toStringAsFixed(latencyMs < 10 ? 1 : 0)} ms',
    ];

    return AppCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: sensorActive
                      ? AppColors.limePill
                      : AppColors.cardBorder,
                  borderRadius: BorderRadius.circular(AppRadius.small * 0.6),
                ),
                child: Icon(
                  sensorActive ? Icons.sensors : Icons.sensors_off_outlined,
                  color: sensorActive
                      ? AppColors.limeDark
                      : AppColors.textSecondary,
                  size: 19,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sensorActive
                          ? 'Sensor Magnetik Aktif'
                          : 'Sensor Magnetik Tidak Aktif',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      detailParts.join(' • '),
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: calibrated
                      ? AppColors.limePill
                      : const Color(0xFFFFF1E2),
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      calibrated ? Icons.check_circle : Icons.info_outline,
                      size: 13,
                      color: calibrated
                          ? AppColors.limeDark
                          : AppColors.warningOrange,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      calibrated ? 'Terkalibrasi' : 'Belum Kalibrasi',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: calibrated
                            ? AppColors.limeDark
                            : AppColors.warningOrange,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (info != null && info.available && info.name != null) ...[
            const SizedBox(height: 8),
            Text(
              [info.name!, if (info.vendor != null) info.vendor!].join(' • '),
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.textSecondary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (info != null && !info.available && _lastSample == null) ...[
            const SizedBox(height: 8),
            const Text(
              'Magnetometer tidak tersedia pada perangkat ini',
              style: TextStyle(fontSize: 11, color: AppColors.warningOrange),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStatsCard() {
    final mean = _displaySampleCount > 0
        ? _sumTotalFieldMicroT / _displaySampleCount
        : 0.0;
    final stdDev = _stdDevMicroT;
    final stdDevNt = stdDev * 1000.0;

    return AppCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Statistik Perekaman',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          const Divider(color: AppColors.cardBorder, height: 18),
          _infoRow('Jumlah sampel', '$_displaySampleCount'),
          _infoRow(
            'Rata-rata total field',
            '${mean.toStringAsFixed(2)} µT  '
                '(${(mean * 1000).toStringAsFixed(0)} nT)',
          ),
          _infoRow(
            'Simpangan baku (σ)',
            '${stdDev.toStringAsFixed(3)} µT  '
                '(${stdDevNt.toStringAsFixed(1)} nT)',
          ),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
            ),
          ),
          Flexible(
            child: Text(
              value,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 12,
                color: AppColors.textPrimary,
              ),
              textAlign: TextAlign.right,
            ),
          ),
        ],
      ),
    );
  }
}
