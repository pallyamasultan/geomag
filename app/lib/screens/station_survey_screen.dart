import 'dart:async';

import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:geolocator/geolocator.dart';

import '../database/app_database.dart';
import '../models/magnetometer_sample.dart';
import '../services/ellipsoid_calibration_service.dart';
import '../services/igrf_service.dart';
import '../services/magnetometer_service.dart';
import '../services/nmea_parser_service.dart';
import '../services/station_aggregation_service.dart';
import '../theme/app_theme.dart';
import '../widgets/app_bottom_nav.dart';
import '../widgets/app_card.dart';
import '../widgets/app_drawer.dart';
import '../widgets/app_header.dart';
import 'anomaly_map_screen.dart';

/// Layar survei stasiun rover: perekaman diam, evaluasi mutu statistik, dan penyimpanan ke database.
class StationSurveyScreen extends StatefulWidget {
  final MagnetometerService? service;
  final AppDatabase? database;
  final StationAggregationService? aggregationService;
  final NmeaParserService? nmeaParser;
  final int recordDurationSeconds;
  final double maxStdDevNt;
  final int minSamples;

  const StationSurveyScreen({
    super.key,
    this.service,
    this.database,
    this.aggregationService,
    this.nmeaParser,
    this.recordDurationSeconds = 5, // Default 5 detik agar ramah awam
    this.maxStdDevNt = 1000.0,
    this.minSamples = 50,
  });

  @override
  State<StationSurveyScreen> createState() => _StationSurveyScreenState();
}

class _StationSurveyScreenState extends State<StationSurveyScreen> {
  late final MagnetometerService _magService;
  late final AppDatabase _database;
  late final StationAggregationService _aggregationService;
  late final NmeaParserService _nmeaParser;

  StreamSubscription<MagnetometerSample>? _subscription;
  Timer? _countdownTimer;

  String? _activeSurveyId;
  final String _activeSurveyName = 'Survei Lapangan Utama';
  int _nextStationSequence = 1;

  final TextEditingController _surveyNameController = TextEditingController();
  final TextEditingController _latController = TextEditingController(
    text: '-6.208800',
  );
  final TextEditingController _lonController = TextEditingController(
    text: '106.845600',
  );
  final TextEditingController _altController = TextEditingController(
    text: '25.0',
  );

  // Mode posisi: Grid Ruangan / Lapangan Lokal (Meter) vs GPS Lintang/Bujur
  bool _useRoomGrid = true;
  final TextEditingController _localXController = TextEditingController(
    text: '0.0',
  );
  final TextEditingController _localYController = TextEditingController(
    text: '0.0',
  );

  bool _useExternalGnss = false;
  NmeaPosition? _externalGnssPosition;
  double? _horizontalAccuracyM;

  int _selectedDurationSeconds = 5;
  bool _showTechnicalDetails = false;
  EllipsoidCalibrationResult? _activeCalibration;

  bool _isRecording = false;
  int _remainingSeconds = 0;
  final List<MagnetometerSample> _stationSamples = [];

  StationAggregationResult? _aggregationResult;
  bool _isSaved = false;

  @override
  void initState() {
    super.initState();
    _magService = widget.service ?? MagnetometerService();
    _database = widget.database ?? AppDatabase();
    _nmeaParser = widget.nmeaParser ?? const NmeaParserService();
    _aggregationService =
        widget.aggregationService ??
        StationAggregationService(
          maxStdDevNt: widget.maxStdDevNt,
          minSamples: widget.minSamples,
        );

    _selectedDurationSeconds = widget.recordDurationSeconds;
    _initSurvey();
    _loadActiveCalibration();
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
    } catch (_) {}
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _subscription?.cancel();
    _surveyNameController.dispose();
    _latController.dispose();
    _lonController.dispose();
    _altController.dispose();
    _localXController.dispose();
    _localYController.dispose();
    if (widget.database == null) {
      _database.close();
    }
    super.dispose();
  }

  Future<void> _initSurvey() async {
    const defaultDeviceId = 'default-device';
    // Pastikan device ada
    await _database.insertDevice(
      const DevicesCompanion(
        id: Value(defaultDeviceId),
        model: Value('Android Device'),
        androidVersion: Value('Current'),
        magnetometerChip: Value('Magnetometer'),
      ),
    );

    const defaultSurveyId = 'survey_default_rover';
    final existing = await (_database.select(
      _database.surveys,
    )..where((tbl) => tbl.id.equals(defaultSurveyId))).getSingleOrNull();

    if (existing == null) {
      final now = DateTime.now();
      await _database.insertSurvey(
        SurveysCompanion.insert(
          id: defaultSurveyId,
          deviceId: defaultDeviceId,
          name: _activeSurveyName,
          date: now,
          mode: 'rover',
          notes: const Value('Survei rover lapangan GeoMag'),
        ),
      );
    }

    // Ambil stasiun terakhir untuk auto-increment sequenceNumber
    final lastStations =
        await (_database.select(_database.stations)
              ..where((tbl) => tbl.surveyId.equals(defaultSurveyId))
              ..orderBy([
                (tbl) => OrderingTerm(
                  expression: tbl.sequenceNumber,
                  mode: OrderingMode.desc,
                ),
              ])
              ..limit(1))
            .get();

    final nextSeq = lastStations.isNotEmpty
        ? lastStations.first.sequenceNumber + 1
        : 1;

    setState(() {
      _activeSurveyId = defaultSurveyId;
      _nextStationSequence = nextSeq;
    });
  }

  void _startStationRecording() {
    setState(() {
      _isRecording = true;
      _isSaved = false;
      _aggregationResult = null;
      _stationSamples.clear();
      _remainingSeconds = _selectedDurationSeconds;
    });

    _subscription?.cancel();
    _subscription = _magService.sampleStream.listen((sample) {
      _stationSamples.add(sample);
      setState(() {});
    });

    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_remainingSeconds > 1) {
        setState(() {
          _remainingSeconds--;
        });
      } else {
        _finishStationRecording();
      }
    });
  }

  void _finishStationRecording() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _subscription?.cancel();
    _subscription = null;

    final thresholdMinSamples = widget.minSamples != 100
        ? widget.minSamples
        : (_selectedDurationSeconds <= 5 ? 50 : 100);

    final result = _aggregationService.aggregateStationSamples(
      samples: _stationSamples,
      calibrationProfile: _activeCalibration,
      customMinSamples: thresholdMinSamples,
    );

    setState(() {
      _isRecording = false;
      _aggregationResult = result;
    });
  }

  Future<void> _saveStationToDatabase() async {
    final res = _aggregationResult;
    final surveyId = _activeSurveyId;
    if (res == null || surveyId == null) return;

    try {
      final currentSeq = _nextStationSequence;
      final stationId = 'st_${surveyId}_$currentSeq';

      double? localX;
      double? localY;
      double? lat;
      double? lon;

      if (_useRoomGrid) {
        localX = double.tryParse(_localXController.text) ?? 0.0;
        localY = double.tryParse(_localYController.text) ?? 0.0;
        lat = -6.208800 + (localY * 0.000009);
        lon = 106.845600 + (localX * 0.000009);
      } else {
        lat = double.tryParse(_latController.text);
        lon = double.tryParse(_lonController.text);
      }

      // 1. Simpan Station
      await _database.insertStation(
        StationsCompanion.insert(
          id: stationId,
          surveyId: surveyId,
          sequenceNumber: currentSeq,
          latitude: Value(lat),
          longitude: Value(lon),
          localX: Value(localX),
          localY: Value(localY),
          environmentNotes: Value(
            'Status: ${res.qualityFlag} - ${res.statusReason}',
          ),
        ),
      );

      // 2. Simpan StationResults
      await _database.saveStationResult(
        StationResultsCompanion.insert(
          id: 'res_$stationId',
          stationId: stationId,
          totalFieldMeanNt: res.meanTotalFieldNt,
          totalFieldStdNt: res.stdDevTotalFieldNt,
          sampleCount: res.sampleCount,
          isAccepted: res.isAccepted,
          rejectionReason: res.isAccepted
              ? const Value.absent()
              : Value(res.statusReason),
        ),
      );

      // 3. Batch simpan sampel mentah (Samples)
      final sampleCompanions = _stationSamples.asMap().entries.map((entry) {
        final idx = entry.key;
        final s = entry.value;
        return SamplesCompanion.insert(
          id: '${stationId}_${s.timestampNs}_$idx',
          stationId: stationId,
          timestampNs: BigInt.from(s.timestampNs),
          rawXMicroT: s.rawXMicroT,
          rawYMicroT: s.rawYMicroT,
          rawZMicroT: s.rawZMicroT,
          biasXMicroT: s.biasXMicroT,
          biasYMicroT: s.biasYMicroT,
          biasZMicroT: s.biasZMicroT,
          accuracy: s.accuracy,
          isUncalibrated: s.isUncalibrated,
          batteryTempC: s.batteryTempC,
          isCharging: s.isCharging,
          isScreenOn: s.isScreenOn,
        );
      }).toList();

      await _database.insertSamplesBatch(sampleCompanions);

      // Otomatis arahkan preset posisi selanjutnya agar mudah bagi pemula
      if (_useRoomGrid) {
        if (currentSeq == 1) {
          _localXController.text = '4.0';
          _localYController.text = '0.0';
        } else if (currentSeq == 2) {
          _localXController.text = '4.0';
          _localYController.text = '4.0';
        } else if (currentSeq == 3) {
          _localXController.text = '0.0';
          _localYController.text = '4.0';
        } else if (currentSeq == 4) {
          _localXController.text = '2.0';
          _localYController.text = '2.0';
        } else {
          final curX = double.tryParse(_localXController.text) ?? 0.0;
          _localXController.text = (curX + 2.0).toStringAsFixed(1);
        }
      }

      setState(() {
        _isSaved = true;
        _nextStationSequence = currentSeq + 1;
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Titik #$currentSeq berhasil disimpan (${(res.meanTotalFieldNt / 1000.0).toStringAsFixed(1)} µT)',
            ),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal menyimpan stasiun ke database: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  /// Perbarui Kunci GPS: baca posisi GPS HP saat ini (lat/bujur/elevasi +
  /// akurasi horizontal) dan isi field koordinat. Tidak mengubah logika
  /// perekaman magnetik.
  Future<void> _refreshGpsPosition() async {
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw StateError('Izin lokasi GPS ditolak');
      }
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        throw StateError('GPS belum aktif di perangkat');
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.best,
          timeLimit: Duration(seconds: 10),
        ),
      );
      if (!mounted) return;

      setState(() {
        _latController.text = pos.latitude.toStringAsFixed(6);
        _lonController.text = pos.longitude.toStringAsFixed(6);
        _altController.text = pos.altitude.toStringAsFixed(1);
        _horizontalAccuracyM = pos.accuracy;
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Kunci GPS diperbarui'
              '${_horizontalAccuracyM != null ? ' • Akurasi ±${_horizontalAccuracyM!.toStringAsFixed(1)} m' : ''}',
            ),
            backgroundColor: AppColors.limeDark,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal memperbarui GPS: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _saveAndOpenMap() async {
    await _saveStationToDatabase();
    if (!mounted || !_isSaved) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            AnomalyMapScreen(database: _database, service: _magService),
      ),
    );
  }

  void _applyNmeaSentence(String sentence) {
    final pos = _nmeaParser.parseSentence(sentence);
    if (pos != null) {
      setState(() {
        _externalGnssPosition = pos;
        _latController.text = pos.latitude.toStringAsFixed(6);
        _lonController.text = pos.longitude.toStringAsFixed(6);
        if (pos.altitudeM != null) {
          _altController.text = pos.altitudeM!.toStringAsFixed(1);
        }
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Posisi GNSS diperbarui: ${pos.fixQuality.label} (HDOP: ${pos.hdop ?? "-"})',
            ),
            backgroundColor: Colors.green.shade700,
          ),
        );
      }
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Kalimat NMEA tidak valid atau checksum salah!'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  void _showNmeaInputDialog() {
    final textController = TextEditingController(
      text:
          '\$GNGGA,072412.00,0653.4800,S,10736.7200,E,4,18,0.65,765.20,M,25.4,M,1.2,0001*41',
    );

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.bluetooth, color: Colors.blue),
            SizedBox(width: 8),
            Text('Input Stream NMEA GNSS', style: TextStyle(fontSize: 16)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Masukkan atau tempel kalimat NMEA (GGA / RMC) dari receiver GNSS eksternal Bluetooth (DGPS / RTK):',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: textController,
              maxLines: 3,
              style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: '\$GNGGA,123456...*CS',
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () {
              final text = textController.text.trim();
              Navigator.pop(ctx);
              if (text.isNotEmpty) {
                _applyNmeaSentence(text);
              }
            },
            child: const Text('Terapkan Koordinat'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmResetSurvey() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.red),
            SizedBox(width: 8),
            Text('Reset Semua Titik?'),
          ],
        ),
        content: Text(
          'Apakah Anda yakin ingin mengosongkan semua titik pada "$_activeSurveyName"?\n\n'
          'Seluruh data titik yang sudah direkam akan dihapus dan Anda bisa mulai kembali dari Titik 1.',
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
            child: const Text('Ya, Reset Bersih'),
          ),
        ],
      ),
    );

    if (confirmed == true && _activeSurveyId != null) {
      await _database.deleteSurveyStations(_activeSurveyId!);
      setState(() {
        _nextStationSequence = 1;
        _aggregationResult = null;
        _isSaved = false;
        _stationSamples.clear();
        _localXController.text = '0.0';
        _localYController.text = '0.0';
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Survei berhasil direset! Anda dapat mulai merekam dari Titik 1.',
            ),
            backgroundColor: Colors.green,
          ),
        );
      }
    }
  }

  Future<void> _deleteLastStation() async {
    if (_nextStationSequence <= 1 || _activeSurveyId == null) return;
    final lastSeq = _nextStationSequence - 1;
    final lastStId = 'st_${_activeSurveyId}_$lastSeq';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.undo, color: Colors.orange),
            SizedBox(width: 8),
            Text('Hapus Titik Terakhir?'),
          ],
        ),
        content: Text(
          'Hapus Titik #$lastSeq dari database? Tindakan ini tidak dapat dibatalkan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.orange.shade800,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Ya, Hapus Titik'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await _database.deleteStation(lastStId);
      setState(() {
        _nextStationSequence = lastSeq;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Titik #$lastSeq berhasil dihapus.'),
            backgroundColor: Colors.orange.shade800,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final res = _aggregationResult;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final textPrimary = isDark ? Colors.white : Colors.black87;
    final textSecondary = isDark ? Colors.white70 : Colors.black54;

    return Scaffold(
      drawer: AppDrawer(
        current: AppDrawerPage.survei,
        database: _database,
        service: _magService,
      ),
      appBar: AppHeader(
        title: 'Survei Rover',
        actions: [
          if (_nextStationSequence > 1)
            IconButton(
              icon: const Icon(Icons.undo),
              tooltip: 'Hapus Titik Terakhir',
              onPressed: _deleteLastStation,
            ),
          IconButton(
            icon: const Icon(
              Icons.delete_outline,
              color: AppColors.warningOrange,
            ),
            tooltip: 'Reset Semua Titik Survei',
            onPressed: _confirmResetSurvey,
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Panduan Alur Langkah demi Langkah (Step-by-Step Flow)
            _buildStepIndicator(theme),

            // Card 1: Info Titik & Koordinat (Langkah 1)
            AppCard(
              padding: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        Text(
                          _activeSurveyName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: textPrimary,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.blue.shade900
                                : Colors.blue.shade100,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            'Stasiun #$_nextStationSequence',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: isDark
                                  ? Colors.blue.shade100
                                  : Colors.blue.shade900,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 20),
                    Text(
                      'Mode Penentuan Posisi:',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(
                            value: true,
                            label: Text(
                              'Grid Ruangan (Meter)',
                              style: TextStyle(fontSize: 11),
                            ),
                            icon: Icon(Icons.grid_4x4, size: 14),
                          ),
                          ButtonSegment(
                            value: false,
                            label: Text(
                              'Koordinat GPS',
                              style: TextStyle(fontSize: 11),
                            ),
                            icon: Icon(Icons.gps_fixed, size: 14),
                          ),
                        ],
                        selected: {_useRoomGrid},
                        onSelectionChanged: (val) {
                          setState(() => _useRoomGrid = val.first);
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_useRoomGrid) ...[
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _localXController,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                    signed: true,
                                  ),
                              decoration: const InputDecoration(
                                labelText: 'Posisi X (Meter)',
                                hintText: '0.0',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: _localYController,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                    signed: true,
                                  ),
                              decoration: const InputDecoration(
                                labelText: 'Posisi Y (Meter)',
                                hintText: '0.0',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Pilihan Cepat Posisi Ruangan:',
                        style: TextStyle(fontSize: 11, color: textSecondary),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          ActionChip(
                            avatar: const Icon(Icons.south_west, size: 14),
                            label: const Text(
                              '(0,0) Kiri Bawah',
                              style: TextStyle(fontSize: 11),
                            ),
                            onPressed: () {
                              setState(() {
                                _localXController.text = '0.0';
                                _localYController.text = '0.0';
                              });
                            },
                          ),
                          ActionChip(
                            avatar: const Icon(Icons.south_east, size: 14),
                            label: const Text(
                              '(4,0) Kanan Bawah',
                              style: TextStyle(fontSize: 11),
                            ),
                            onPressed: () {
                              setState(() {
                                _localXController.text = '4.0';
                                _localYController.text = '0.0';
                              });
                            },
                          ),
                          ActionChip(
                            avatar: const Icon(Icons.north_east, size: 14),
                            label: const Text(
                              '(4,4) Kanan Atas',
                              style: TextStyle(fontSize: 11),
                            ),
                            onPressed: () {
                              setState(() {
                                _localXController.text = '4.0';
                                _localYController.text = '4.0';
                              });
                            },
                          ),
                          ActionChip(
                            avatar: const Icon(Icons.north_west, size: 14),
                            label: const Text(
                              '(0,4) Kiri Atas',
                              style: TextStyle(fontSize: 11),
                            ),
                            onPressed: () {
                              setState(() {
                                _localXController.text = '0.0';
                                _localYController.text = '4.0';
                              });
                            },
                          ),
                          ActionChip(
                            avatar: const Icon(Icons.crop_free, size: 14),
                            label: const Text(
                              '(2,2) Tengah',
                              style: TextStyle(fontSize: 11),
                            ),
                            onPressed: () {
                              setState(() {
                                _localXController.text = '2.0';
                                _localYController.text = '2.0';
                              });
                            },
                          ),
                        ],
                      ),
                    ] else ...[
                      _buildGpsInfoPanel(textPrimary, textSecondary),
                      const SizedBox(height: 12),
                      Text(
                        'Sumber Posisi (GPS):',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: textPrimary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<bool>(
                          segments: const [
                            ButtonSegment(
                              value: false,
                              label: Text(
                                'GPS HP Internal',
                                style: TextStyle(fontSize: 11),
                              ),
                              icon: Icon(Icons.smartphone, size: 14),
                            ),
                            ButtonSegment(
                              value: true,
                              label: Text(
                                'NMEA Eksternal',
                                style: TextStyle(fontSize: 11),
                              ),
                              icon: Icon(Icons.bluetooth, size: 14),
                            ),
                          ],
                          selected: {_useExternalGnss},
                          onSelectionChanged: (val) {
                            setState(() => _useExternalGnss = val.first);
                          },
                        ),
                      ),
                      if (_useExternalGnss) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: _externalGnssPosition != null
                                ? Colors.green.withValues(alpha: 0.15)
                                : Colors.orange.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: _externalGnssPosition != null
                                  ? Colors.green.shade400
                                  : Colors.orange.shade400,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                _externalGnssPosition != null
                                    ? Icons.gps_fixed
                                    : Icons.gps_not_fixed,
                                size: 20,
                                color: _externalGnssPosition != null
                                    ? (isDark
                                          ? Colors.greenAccent
                                          : Colors.green.shade700)
                                    : (isDark
                                          ? Colors.orangeAccent
                                          : Colors.orange.shade700),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _externalGnssPosition != null
                                          ? 'Fix: ${_externalGnssPosition!.fixQuality.label} (Sat: ${_externalGnssPosition!.satellites ?? "-"}, HDOP: ${_externalGnssPosition!.hdop ?? "-"})'
                                          : 'Belum ada kalimat NMEA terhubung',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: textPrimary,
                                      ),
                                    ),
                                    if (_externalGnssPosition != null)
                                      Text(
                                        'Alt: ${_externalGnssPosition!.altitudeM?.toStringAsFixed(1) ?? "-"}m • Tipe: ${_externalGnssPosition!.sentenceType}',
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: textSecondary,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              TextButton.icon(
                                icon: const Icon(Icons.input, size: 16),
                                label: const Text(
                                  'Input NMEA',
                                  style: TextStyle(fontSize: 11),
                                ),
                                onPressed: _showNmeaInputDialog,
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Text(
                        'Koordinat Lokasi Stasiun:',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: textPrimary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _latController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Latitude',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: _lonController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Longitude',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 80,
                            child: TextField(
                              controller: _altController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Elev (m)',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Card 2: Perekaman Diam Real-Time (Langkah 2)
            AppCard(
              padding: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primaryContainer,
                            shape: BoxShape.circle,
                          ),
                          child: Text(
                            '2',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: theme.colorScheme.onPrimaryContainer,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Icon(
                          _isRecording
                              ? Icons.hourglass_top_rounded
                              : Icons.pan_tool_alt_outlined,
                          color: _isRecording
                              ? (isDark ? Colors.amberAccent : Colors.indigo)
                              : (isDark
                                    ? Colors.tealAccent
                                    : Colors.teal.shade700),
                          size: 22,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            _isRecording
                                ? 'Merekam... Tahan HP Diam! ($_remainingSeconds s)'
                                : 'Pegang HP Diam & Tenang',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: _isRecording
                                  ? (isDark
                                        ? Colors.amberAccent
                                        : Colors.indigo)
                                  : textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      '100 sampel per detik (100 Hz)',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_isRecording) ...[
                      LinearProgressIndicator(
                        value:
                            (_selectedDurationSeconds - _remainingSeconds) /
                            _selectedDurationSeconds,
                        minHeight: 10,
                        borderRadius: BorderRadius.circular(5),
                        backgroundColor: isDark
                            ? Colors.grey.shade800
                            : Colors.grey.shade200,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          isDark ? Colors.tealAccent : Colors.indigo,
                        ),
                      ),
                      const SizedBox(height: 12),
                    ] else ...[
                      // Pilihan Durasi Pengukuran (Pakai Wrap agar tidak overflow di layar kecil)
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        alignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Waktu Uji:',
                            style: TextStyle(
                              fontSize: 12,
                              color: textSecondary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          ChoiceChip(
                            label: const Text(
                              '5 Detik',
                              style: TextStyle(fontSize: 11),
                            ),
                            selected: _selectedDurationSeconds == 5,
                            onSelected: (sel) {
                              if (sel) {
                                setState(() => _selectedDurationSeconds = 5);
                              }
                            },
                          ),
                          ChoiceChip(
                            label: const Text(
                              '10 Detik',
                              style: TextStyle(fontSize: 11),
                            ),
                            selected: _selectedDurationSeconds == 10,
                            onSelected: (sel) {
                              if (sel) {
                                setState(() => _selectedDurationSeconds = 10);
                              }
                            },
                          ),
                          ChoiceChip(
                            label: const Text(
                              '30 Detik',
                              style: TextStyle(fontSize: 11),
                            ),
                            selected: _selectedDurationSeconds == 30,
                            onSelected: (sel) {
                              if (sel) {
                                setState(() => _selectedDurationSeconds = 30);
                              }
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: _buildStatBox(
                            'Sampel Terkumpul',
                            '${_stationSamples.length} Sampel',
                            Icons.data_usage,
                            theme,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _buildStatBox(
                            'Target Waktu',
                            '$_selectedDurationSeconds Detik',
                            Icons.timer_outlined,
                            theme,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Tombol Mulai Rekam Stasiun
            ElevatedButton.icon(
              icon: Icon(_isRecording ? Icons.hourglass_top : Icons.play_arrow),
              label: Text(
                _isRecording
                    ? 'Sedang Merekam... Mohon Tahan Diam ($_remainingSeconds s)'
                    : 'Mulai Rekam Titik ($_selectedDurationSeconds Detik)',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16),
                minimumSize: const Size.fromHeight(54),
              ),
              onPressed: _isRecording ? null : _startStationRecording,
            ),
            const SizedBox(height: 16),

            // Banner Hasil Evaluasi Mutu (Langkah 3)
            if (res != null) ...[
              _buildResultCard(res, theme),
              const SizedBox(height: 14),

              // Tombol Simpan / Ulangi / Lanjut
              if (res.isAccepted) ...[
                if (!_isSaved) ...[
                  ElevatedButton.icon(
                    icon: const Icon(Icons.map_outlined),
                    label: const Text(
                      'Simpan & Lihat di Peta 2D',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      minimumSize: const Size.fromHeight(52),
                    ),
                    onPressed: _saveAndOpenMap,
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.refresh),
                    label: const Text(
                      'Ulangi Perekaman',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      minimumSize: const Size.fromHeight(52),
                    ),
                    onPressed: _startStationRecording,
                  ),
                ] else
                  _buildPostSaveActions(theme),
              ] else
                ElevatedButton.icon(
                  icon: const Icon(Icons.refresh),
                  label: const Text(
                    'Ulangi Perekaman',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                  onPressed: _startStationRecording,
                ),
            ],
          ],
        ),
      ),
      bottomNavigationBar: AppBottomNav(
        current: AppNavTab.survei,
        database: _database,
        service: _magService,
      ),
    );
  }

  Widget _buildGpsInfoPanel(Color textPrimary, Color textSecondary) {
    String deg(String raw) {
      final v = double.tryParse(raw.trim());
      if (v == null) return raw;
      return v.toStringAsFixed(6);
    }

    String number1(String raw) {
      final v = double.tryParse(raw.trim());
      if (v == null) return raw;
      return v.toStringAsFixed(1);
    }

    int? utmZone() {
      final lon = double.tryParse(_lonController.text.trim());
      if (lon == null) return null;
      final zone = ((lon + 180.0) / 6.0).floor() + 1;
      return zone.clamp(1, 60);
    }

    String hemisphere() {
      final lat = double.tryParse(_latController.text.trim());
      if (lat == null) return '';
      return lat < 0 ? 'S' : 'N';
    }

    final zone = utmZone();
    final satellites = _externalGnssPosition?.satellites;
    final accuracy = _horizontalAccuracyM;
    final elevation = number1(_altController.text);
    final zoneLabel = zone == null ? '—' : '$zone${hemisphere()}';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.limePill,
        borderRadius: BorderRadius.circular(AppRadius.small),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.gps_fixed, size: 17, color: AppColors.limeDark),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Kunci Satelit GNSS',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.limeDark,
                  ),
                ),
              ),
              Text(
                satellites == null ? '— Satelit' : '$satellites Satelit',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.limeDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _gpsInfoRow(
            'Lintang',
            '${deg(_latController.text)}°',
            textPrimary,
            textSecondary,
          ),
          _gpsInfoRow(
            'Bujur',
            '${deg(_lonController.text)}°',
            textPrimary,
            textSecondary,
          ),
          _gpsInfoRow(
            'Akurasi Horizontal',
            accuracy == null
                ? '±— Meter'
                : '±${accuracy.toStringAsFixed(1)} Meter',
            textPrimary,
            textSecondary,
          ),
          _gpsInfoRow(
            'Elevasi & Zona',
            '$elevation m • $zoneLabel',
            textPrimary,
            textSecondary,
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.refresh, size: 17),
              label: const Text('Perbarui Kunci GPS'),
              onPressed: _refreshGpsPosition,
            ),
          ),
        ],
      ),
    );
  }

  Widget _gpsInfoRow(
    String label,
    String value,
    Color textPrimary,
    Color textSecondary,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: textSecondary)),
          Flexible(
            child: Text(
              value,
              style: AppTypography.mono(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: textPrimary,
              ),
              textAlign: TextAlign.right,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStepIndicator(ThemeData theme) {
    final currentStep = _isSaved
        ? 3
        : (_aggregationResult != null ? 3 : (_isRecording ? 2 : 1));

    Widget stepPill(int stepNumber, String title, bool isActive, bool isDone) {
      final selected = isActive || isDone;
      final bg = isDone
          ? AppColors.limeDark
          : (isActive
                ? AppColors.lime
                : AppColors.cardBorder.withValues(alpha: 0.5));
      final fg = isDone
          ? Colors.white
          : (isActive ? AppColors.limeDarker : AppColors.textSecondary);

      return Expanded(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          margin: const EdgeInsets.symmetric(horizontal: 3),
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: selected
                ? Border.all(color: AppColors.limeDark.withValues(alpha: 0.3))
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (isDone) ...[
                const Icon(Icons.check, size: 13, color: Colors.white),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  '$stepNumber. $title',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          stepPill(1, 'Posisi', currentStep == 1, currentStep > 1),
          stepPill(2, 'Rekam', currentStep == 2, currentStep > 2),
          stepPill(3, 'Simpan', currentStep == 3, _isSaved),
        ],
      ),
    );
  }

  Widget _buildFigmaResultDetails(
    StationAggregationResult res,
    Color textPrimary,
    Color textSecondary,
  ) {
    final components = res.calibratedMeanMicroT ?? res.rawMeanMicroT;
    final bx = components.isNotEmpty ? components[0] : null;
    final by = components.length > 1 ? components[1] : null;
    final bz = components.length > 2 ? components[2] : null;

    final sigmaMicroT = res.stdDevTotalFieldNt / 1000.0;
    final meanMicroT = res.meanTotalFieldNt / 1000.0;
    final targetSamples = _selectedDurationSeconds * 100; // 100 sampel/detik
    final deltaTNt = _resultDeltaTNt(res);
    final stationLabel = 'P$_nextStationSequence';
    final positionLabel = _resultPositionLabel();

    Widget row(String label, String value, {bool highlight = false}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 4,
              child: Text(
                label,
                style: TextStyle(fontSize: 12, color: textSecondary),
              ),
            ),
            Expanded(
              flex: 5,
              child: Text(
                value,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: highlight ? AppColors.limeDark : textPrimary,
                ),
                textAlign: TextAlign.right,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.limePill,
        borderRadius: BorderRadius.circular(AppRadius.small),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Fluks rata-rata $_selectedDurationSeconds detik '
            'σ = ${sigmaMicroT.toStringAsFixed(3)} µT',
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppColors.limeDark,
            ),
          ),
          const SizedBox(height: 8),
          row(
            'Fluks rata-rata',
            '${res.meanTotalFieldNt.toStringAsFixed(3)} nT '
                '(${meanMicroT.toStringAsFixed(2)} µT)',
            highlight: true,
          ),
          row('Bx', _formatComponentMicroT(bx)),
          row('By', _formatComponentMicroT(by)),
          row('Bz', _formatComponentMicroT(bz)),
          row('Koreksi Diurnal Base', '— (Tidak ada data base)'),
          row(
            'Anomali ΔT (IGRF-13)',
            deltaTNt == null ? '—' : '${_formatSigned(deltaTNt)} nT',
            highlight: deltaTNt != null,
          ),
          row('Status Kualitas', res.qualityFlag),
          row('Progres', '${res.sampleCount}/$targetSamples'),
          row('Stasiun', '$stationLabel • $positionLabel'),
          const SizedBox(height: 4),
          Text(
            res.statusReason,
            style: TextStyle(fontSize: 11, color: textSecondary, height: 1.3),
          ),
        ],
      ),
    );
  }

  String _formatComponentMicroT(double? value) {
    if (value == null) return '—';
    return '${_formatSigned(value)} µT';
  }

  static String _formatSigned(double value, {int digits = 1}) {
    final s = value.abs().toStringAsFixed(digits);
    return value >= 0 ? '+$s' : '-$s';
  }

  double? _resultDeltaTNt(StationAggregationResult res) {
    try {
      final double lat;
      final double lon;
      if (_useRoomGrid) {
        final localX = double.tryParse(_localXController.text) ?? 0.0;
        final localY = double.tryParse(_localYController.text) ?? 0.0;
        lat = -6.208800 + (localY * 0.000009);
        lon = 106.845600 + (localX * 0.000009);
      } else {
        final parsedLat = double.tryParse(_latController.text);
        final parsedLon = double.tryParse(_lonController.text);
        if (parsedLat == null || parsedLon == null) return null;
        lat = parsedLat;
        lon = parsedLon;
      }

      const igrf = IgrfService();
      final fIgrfNt = igrf
          .calculate(latitudeDeg: lat, longitudeDeg: lon, date: DateTime.now())
          .fTotalNt;
      return igrf.calculateDeltaTNt(
        observedTotalFieldNt: res.meanTotalFieldNt,
        // Koreksi diurnal base belum ada di stream stasiun ini.
        diurnalCorrectionNt: null,
        fIgrfNt: fIgrfNt,
      );
    } catch (_) {
      return null;
    }
  }

  String _resultPositionLabel() {
    if (!_useRoomGrid) {
      final lat = _latController.text.trim();
      final lon = _lonController.text.trim();
      return 'GPS $lat, $lon';
    }

    final x = double.tryParse(_localXController.text) ?? 0.0;
    final y = double.tryParse(_localYController.text) ?? 0.0;
    final xs = x.toStringAsFixed(0);
    final ys = y.toStringAsFixed(0);

    String? named;
    if (x == 0 && y == 0) named = 'Kiri Bawah';
    if (x == 4 && y == 0) named = 'Kanan Bawah';
    if (x == 4 && y == 4) named = 'Kanan Atas';
    if (x == 0 && y == 4) named = 'Kiri Atas';
    if (x == 2 && y == 2) named = 'Tengah';

    final grid = '($xs,$ys)';
    return named == null ? grid : '$grid $named';
  }

  Widget _buildResultCard(StationAggregationResult res, ThemeData theme) {
    final isDark = theme.brightness == Brightness.dark;

    final cardBg = res.isAccepted
        ? (isDark ? const Color(0xFF132A17) : Colors.green.shade50)
        : (isDark ? const Color(0xFF2E1515) : Colors.red.shade50);
    final cardBorder = res.isAccepted
        ? (isDark ? Colors.green.shade600 : Colors.green.shade400)
        : (isDark ? Colors.red.shade400 : Colors.red.shade300);
    final titleColor = res.isAccepted
        ? (isDark ? const Color(0xFF81C784) : Colors.green.shade900)
        : (isDark ? const Color(0xFFE57373) : Colors.red.shade900);
    final textPrimary = isDark ? Colors.white : Colors.black87;
    final textSecondary = isDark ? Colors.white70 : Colors.black54;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cardBorder, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                res.isAccepted
                    ? Icons.check_circle
                    : Icons.warning_amber_rounded,
                color: res.isAccepted
                    ? (isDark ? Colors.greenAccent : Colors.green.shade700)
                    : (isDark ? Colors.redAccent : Colors.red.shade700),
                size: 26,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  res.isAccepted
                      ? '✓ Titik Stasiun Berhasil Direkam!'
                      : '⚠️ HP Tadi Agak Bergoyang',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: titleColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            res.isAccepted
                ? 'Posisi HP tenang dan hasil pengukuran medan magnetik stabil.'
                : 'Sensor mendeteksi HP bergerak saat merekam. Mohon tahan HP tetap diam dan tenang selama $_selectedDurationSeconds detik ya.',
            style: TextStyle(fontSize: 13, color: textPrimary, height: 1.4),
          ),
          Divider(height: 20, color: isDark ? Colors.white24 : Colors.black12),
          _buildFigmaResultDetails(res, textPrimary, textSecondary),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Kekuatan Medan Magnet:',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: textPrimary,
                ),
              ),
              Text(
                '${res.meanTotalFieldNt.toStringAsFixed(0)} nT',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: res.isAccepted
                      ? (isDark ? Colors.greenAccent : Colors.green.shade800)
                      : (isDark ? Colors.orangeAccent : Colors.orange.shade900),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Data Terkumpul:', style: TextStyle(color: textSecondary)),
              Text(
                '${res.sampleCount} sampel ($_selectedDurationSeconds detik)',
                style: TextStyle(
                  color: textPrimary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),

          // Penjelasan Ramah Pemula untuk Hasil Ini
          if (res.isAccepted) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.black38
                    : Colors.white.withValues(alpha: 0.8),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: isDark ? Colors.white12 : Colors.green.shade200,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.lightbulb_outline,
                        size: 16,
                        color: Colors.amber,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Arti & Manfaat Hasil Titik Ini:',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: textPrimary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '• Nilai ${res.meanTotalFieldNt.toStringAsFixed(0)} nT: ${_interpretMagneticValue(res.meanTotalFieldNt)}',
                    style: TextStyle(
                      fontSize: 11,
                      color: textSecondary,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '• Untuk apa data ini? Data ini dicatat sebagai Titik Stasiun #$_nextStationSequence. Untuk membentuk Peta Sebaran Batuan/Logam 2D, lakukan rekam di minimal 3–5 titik berbeda (misal bergeser beberapa langkah).',
                    style: TextStyle(
                      fontSize: 11,
                      color: textSecondary,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
          ],

          // Rincian Teknis Geofisika (Expandable / Toggle)
          const SizedBox(height: 10),
          InkWell(
            onTap: () {
              setState(() => _showTechnicalDetails = !_showTechnicalDetails);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    _showTechnicalDetails
                        ? 'Sembunyikan Rincian Teknis ▲'
                        : 'Lihat Rincian Teknis Geofisika ▼',
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark
                          ? Colors.lightBlueAccent
                          : Colors.indigo.shade700,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_showTechnicalDetails) ...[
            Divider(
              height: 16,
              color: isDark ? Colors.white24 : Colors.black12,
            ),
            _buildResultRow(
              'Simpangan Baku (σ):',
              '${res.stdDevTotalFieldNt.toStringAsFixed(1)} nT (Batas < 1000 nT)',
              textSecondary,
              textPrimary,
            ),
            _buildResultRow(
              'Median Medan Total:',
              '${res.medianTotalFieldNt.toStringAsFixed(1)} nT',
              textSecondary,
              textPrimary,
            ),
            _buildResultRow(
              'Status Asli:',
              '${res.qualityFlag} (${res.statusReason})',
              textSecondary,
              textPrimary,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPostSaveActions(ThemeData theme) {
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF142E18) : Colors.green.shade100,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.green.shade600),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                Icons.check_circle,
                color: isDark ? Colors.greenAccent : Colors.green.shade800,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Titik Stasiun Tersimpan di Database! ✓',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: isDark
                        ? Colors.green.shade100
                        : Colors.green.shade900,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ElevatedButton.icon(
            icon: const Icon(Icons.arrow_forward),
            label: Text(
              'Lanjut Rekam Titik Stasiun #$_nextStationSequence (Pindah Posisi)',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            style: ElevatedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
              backgroundColor: Colors.green.shade700,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: () {
              setState(() {
                _aggregationResult = null;
                _stationSamples.clear();
                _isSaved = false;
              });
            },
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.map_outlined),
            label: const Text(
              'Buka & Lihat Peta Anomali 2D Sekarang',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 12),
              foregroundColor: isDark
                  ? Colors.tealAccent
                  : Colors.teal.shade800,
              side: BorderSide(
                color: isDark ? Colors.tealAccent : Colors.teal.shade700,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => AnomalyMapScreen(
                    database: _database,
                    service: _magService,
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  String _interpretMagneticValue(double valueNt) {
    if (valueNt >= 38000 && valueNt <= 48000) {
      return 'Kondisi normal medan bumi di wilayah Indonesia.';
    } else if (valueNt > 48000) {
      return 'Medan magnet tinggi (ada respons batuan mineral magnetik atau struktur logam lokal).';
    } else {
      return 'Medan magnet rendah (anomali negatif lokal).';
    }
  }

  Widget _buildStatBox(
    String label,
    String value,
    IconData icon,
    ThemeData theme,
  ) {
    final isDark = theme.brightness == Brightness.dark;
    return Column(
      children: [
        Icon(icon, color: isDark ? Colors.tealAccent : Colors.teal.shade700),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            maxLines: 1,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: theme.colorScheme.onSurface,
            ),
          ),
        ),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: isDark ? Colors.white60 : Colors.blueGrey.shade600,
          ),
        ),
      ],
    );
  }

  Widget _buildResultRow(
    String label,
    String value,
    Color labelColor,
    Color valueColor,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: labelColor)),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }
}
