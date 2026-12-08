import 'dart:math';
import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import 'app_card.dart';

/// Kartu Fluktuasi Real-Time (kartu HITAM): grafik waveform lime.
///
/// [historyNt] riwayat total field dalam nanoTesla (nT). Satuan tampilan
/// ringkasan di kartu ini µT; nilai dihitung live dari [historyNt], bukan
/// hardcode.
class LiveWaveformChart extends StatelessWidget {
  /// Riwayat nilai medan magnetik terkini dalam nanoTesla (nT).
  final List<double> historyNt;

  /// Ketinggian kanvas grafik.
  final double height;

  const LiveWaveformChart({
    super.key,
    required this.historyNt,
    this.height = 150.0,
  });

  @override
  Widget build(BuildContext context) {
    final hasData = historyNt.isNotEmpty;
    final currentVal = hasData ? historyNt.last : 0.0;
    final minVal = hasData ? historyNt.reduce(min) : 0.0;
    final maxVal = hasData ? historyNt.reduce(max) : 0.0;

    final minMicroT = minVal / 1000.0;
    final maxMicroT = maxVal / 1000.0;
    final currentMicroT = currentVal / 1000.0;
    final halfSpanMicroT = ((maxVal - minVal).abs() / 1000.0) / 2.0;

    final rangeLabel = hasData
        ? 'Buffer 100 Hz • Rentang ${minMicroT.toStringAsFixed(1)}–${maxMicroT.toStringAsFixed(1)} µT'
        : 'Buffer 100 Hz • Rentang —';

    return AppCard(
      color: AppColors.black,
      borderColor: AppColors.black,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: AppColors.lime.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(AppRadius.small * 0.6),
                ),
                child: const Icon(
                  Icons.show_chart,
                  color: AppColors.lime,
                  size: 17,
                ),
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Fluktuasi Real-Time',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textOnBlack,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.lime.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: const BoxDecoration(
                        color: AppColors.lime,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    const Text(
                      'LIVE',
                      style: TextStyle(
                        color: AppColors.lime,
                        fontWeight: FontWeight.w800,
                        fontSize: 10,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: height,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.small * 0.6),
              child: CustomPaint(
                painter: _WaveformPainter(
                  values: historyNt,
                  primaryColor: AppColors.lime,
                  gridColor: Colors.white.withValues(alpha: 0.08),
                  fillColor: AppColors.lime.withValues(alpha: 0.14),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  rangeLabel,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textOnBlackMuted,
                    fontWeight: FontWeight.w500,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                hasData
                    ? 'Simpangan Δ: ±${halfSpanMicroT.toStringAsFixed(2)} µT'
                    : 'Simpangan Δ: ±—',
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.textOnBlackMuted,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Sekarang',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textOnBlack,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                hasData ? '${currentMicroT.toStringAsFixed(3)} µT' : '—',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.lime,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _WaveformPainter extends CustomPainter {
  final List<double> values;
  final Color primaryColor;
  final Color gridColor;
  final Color fillColor;

  _WaveformPainter({
    required this.values,
    required this.primaryColor,
    required this.gridColor,
    required this.fillColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Latar kanvas.
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, h),
      Paint()..color = AppColors.black,
    );

    // Kisi-kisi.
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1.0;

    for (var i = 1; i <= 3; i++) {
      final y = h * (i / 4.0);
      canvas.drawLine(Offset(0, y), Offset(w, y), gridPaint);
    }
    for (var i = 1; i <= 4; i++) {
      final x = w * (i / 5.0);
      canvas.drawLine(Offset(x, 0), Offset(x, h), gridPaint);
    }

    if (values.length < 2) return;

    // Skala min/max + padding vertikal.
    var minVal = values.reduce(min);
    var maxVal = values.reduce(max);

    if ((maxVal - minVal) < 500.0) {
      final mid = (minVal + maxVal) / 2.0;
      minVal = mid - 250.0;
      maxVal = mid + 250.0;
    } else {
      final span = maxVal - minVal;
      minVal -= span * 0.1;
      maxVal += span * 0.1;
    }

    final range = maxVal - minVal;
    if (range <= 0) return;

    final linePath = Path();
    final fillPath = Path();
    final stepX = w / (values.length - 1);

    for (var i = 0; i < values.length; i++) {
      final x = i * stepX;
      final normalizedY = (values[i] - minVal) / range;
      final y = h - (normalizedY * h).clamp(0.0, h);

      if (i == 0) {
        linePath.moveTo(x, y);
        fillPath.moveTo(x, h);
        fillPath.lineTo(x, y);
      } else {
        linePath.lineTo(x, y);
        fillPath.lineTo(x, y);
      }
    }

    fillPath.lineTo(w, h);
    fillPath.close();

    canvas.drawPath(fillPath, Paint()..color = fillColor);

    final linePaint = Paint()
      ..color = primaryColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(linePath, linePaint);

    final lastNormY = (values.last - minVal) / range;
    final lastY = h - (lastNormY * h).clamp(0.0, h);
    canvas.drawCircle(Offset(w, lastY), 4.5, Paint()..color = primaryColor);
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) => true;
}
