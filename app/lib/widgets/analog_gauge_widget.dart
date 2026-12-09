import 'dart:math';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'app_card.dart';

/// Kartu Fluks Magnetik: gauge setengah lingkarian 0–100 + badge status.
///
/// [valueNt] total medan magnetik dalam nanoTesla (nT); ditampilkan dalam
/// mikroTesla (µT). Skala [minNt]/[maxNt] dalam nT (default 0–100 µT).
class AnalogGaugeWidget extends StatelessWidget {
  /// Nilai medan magnetik total dalam nanoTesla (nT).
  final double valueNt;

  /// Nilai minimum skala jarum dalam nT (default 0).
  final double minNt;

  /// Nilai maksimum skala jarum dalam nT (default 100.000 nT = 100 µT).
  final double maxNt;

  /// Anomali ΔT dalam nT kalau sudah tersedia dari data stasiun / anomali.
  final double? deltaTNt;

  /// Label baseline koreksi medan (Figma: "Baseline IGRF-13 Aktif").
  final String baselineLabel;

  /// Alasan ΔT belum tersedia (mis. GPS nonaktif/izin ditolak). Ditampilkan
  /// kecil di bawah badge supaya pengguna tahu data apa yang kurang.
  final String? deltaTUnavailableReason;

  const AnalogGaugeWidget({
    super.key,
    required this.valueNt,
    this.minNt = 0.0,
    this.maxNt = 100000.0,
    this.deltaTNt,
    this.deltaTUnavailableReason,
    this.baselineLabel = 'Baseline IGRF-13 Aktif',
  });

  /// Status kondisi medan magnetik berdasarkan kekuatan bacaan.
  ({String label, Color color, IconData icon}) get statusInfo {
    // Normal medan bumi di Indonesia berkisar antara ~38.000 - 46.000 nT.
    if (valueNt < 30000) {
      return (
        label: 'Medan Magnet Rendah',
        color: AppColors.limeDark,
        icon: Icons.south,
      );
    } else if (valueNt <= 52000) {
      return (
        label: 'Bumi Normal',
        color: AppColors.limeDark,
        icon: Icons.check_circle_outline,
      );
    } else if (valueNt <= 65000) {
      return (
        label: 'Anomali Magnetik Sedang',
        color: AppColors.warningOrange,
        icon: Icons.warning_amber_rounded,
      );
    } else {
      return (
        label: 'Terdeteksi Batuan / Logam Kuat!',
        color: AppColors.warningOrange,
        icon: Icons.offline_bolt,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = statusInfo;
    final valueMicroT = valueNt / 1000.0;
    final scaleMaxMicroT = maxNt / 1000.0;

    return AppCard(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: AppColors.limePill,
                  borderRadius: BorderRadius.circular(AppRadius.small * 0.6),
                ),
                child: const Icon(
                  Icons.speed,
                  color: AppColors.limeDark,
                  size: 17,
                ),
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Fluks Magnetik',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              _Badge(
                label: status.label,
                color: status.color,
                icon: status.icon,
                background: status.color == AppColors.warningOrange
                    ? AppColors.warningOrange.withValues(alpha: 0.12)
                    : AppColors.limePill,
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 170,
            width: double.infinity,
            child: CustomPaint(
              painter: _GaugePainter(
                value: valueNt,
                minLimit: minNt,
                maxLimit: maxNt,
              ),
            ),
          ),
          // Nilai sensor real-time (bukan hardcode Figma).
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                valueMicroT.toStringAsFixed(2),
                style: AppTypography.number(
                  fontSize: 34,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(width: 6),
              const Text(
                'µT',
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontWeight: FontWeight.w600,
                  fontSize: 15,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '0–${scaleMaxMicroT.toStringAsFixed(0)}',
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 11,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              _Badge(
                label: baselineLabel,
                icon: Icons.verified_outlined,
                color: AppColors.limeDark,
                background: AppColors.limePill,
              ),
              _Badge(
                label: deltaTNt == null
                    ? 'ΔT: —'
                    : 'ΔT: ${_formatSigned(deltaTNt!)} nT',
                icon: Icons.show_chart,
                color: AppColors.warningOrange,
                background: AppColors.warningOrange.withValues(alpha: 0.10),
              ),
            ],
          ),
          if (deltaTNt == null && deltaTUnavailableReason != null) ...[
            const SizedBox(height: 6),
            Text(
              deltaTUnavailableReason!,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 10.5,
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _formatSigned(double v) {
    final s = v.abs().toStringAsFixed(0);
    return v >= 0 ? '+$s' : '-$s';
  }
}

class _Badge extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Color color;
  final Color background;

  const _Badge({
    required this.label,
    this.icon,
    required this.color,
    required this.background,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 4),
          ],
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.w700,
                fontSize: 10.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GaugePainter extends CustomPainter {
  final double value;
  final double minLimit;
  final double maxLimit;

  _GaugePainter({
    required this.value,
    required this.minLimit,
    required this.maxLimit,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.94);
    final radius = min(size.width / 2 - 14, size.height * 0.80);

    // Gauge setengah lingkarian.
    const startAngle = pi; // kiri
    const sweepAngle = pi; // 180°
    const strokeWidth = 15.0;

    final arcRect = Rect.fromCircle(center: center, radius: radius);

    // Latar busur.
    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = AppColors.cardBorder;
    canvas.drawArc(arcRect, startAngle, sweepAngle, false, trackPaint);

    // Busur aksen lime proporsional nilai (skala 0–100 µT).
    final span = max(1e-6, maxLimit - minLimit);
    final clampedValue = value.clamp(minLimit, maxLimit);
    final ratio = (clampedValue - minLimit) / span;

    final activePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = AppColors.lime;
    canvas.drawArc(arcRect, startAngle, sweepAngle * ratio, false, activePaint);

    // Skala ujung 0 – 100.
    _paintScaleLabel(canvas, center, radius, startAngle, '0');
    _paintScaleLabel(canvas, center, radius, startAngle + sweepAngle, '100');

    // Jarum penunjuk.
    final needleAngle = startAngle + (ratio * sweepAngle);
    final needleLength = radius - 18;
    final needleEnd = Offset(
      center.dx + needleLength * cos(needleAngle),
      center.dy + needleLength * sin(needleAngle),
    );

    final needlePaint = Paint()
      ..color = AppColors.textPrimary
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(center, needleEnd, needlePaint);

    // Poros jarum.
    canvas.drawCircle(center, 7, Paint()..color = AppColors.textPrimary);
    canvas.drawCircle(center, 3, Paint()..color = Colors.white);
  }

  void _paintScaleLabel(
    Canvas canvas,
    Offset center,
    double radius,
    double angle,
    String text,
  ) {
    final labelRadius = radius - 26;
    final pos = Offset(
      center.dx + labelRadius * cos(angle),
      center.dy + labelRadius * sin(angle),
    );
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          color: AppColors.textSecondary,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, pos - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _GaugePainter oldDelegate) {
    return oldDelegate.value != value ||
        oldDelegate.minLimit != minLimit ||
        oldDelegate.maxLimit != maxLimit;
  }
}
