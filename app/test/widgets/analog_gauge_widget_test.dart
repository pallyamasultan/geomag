import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geomag/widgets/analog_gauge_widget.dart';

void main() {
  testWidgets('AnalogGaugeWidget menampilkan nilai µT dan status yang tepat', (
    tester,
  ) async {
    // 1. Normal medan bumi (45.000 nT = 45 µT)
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: AnalogGaugeWidget(valueNt: 45000.0)),
      ),
    );

    expect(find.text('Fluks Magnetik'), findsOneWidget);
    expect(find.text('Bumi Normal'), findsOneWidget);
    expect(find.text('45.00'), findsOneWidget);
    expect(find.text('µT'), findsOneWidget);
    expect(find.text('Baseline IGRF-13 Aktif'), findsOneWidget);

    // 2. Anomali kuat (75.000 nT)
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: AnalogGaugeWidget(valueNt: 75000.0)),
      ),
    );

    expect(find.text('Terdeteksi Batuan / Logam Kuat!'), findsOneWidget);
    expect(find.text('75.00'), findsOneWidget);

    // 3. Medan rendah (25.000 nT)
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: AnalogGaugeWidget(valueNt: 25000.0)),
      ),
    );

    expect(find.text('Medan Magnet Rendah'), findsOneWidget);
    expect(find.text('25.00'), findsOneWidget);
  });

  testWidgets('AnalogGaugeWidget menampilkan ΔT kalau tersedia', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AnalogGaugeWidget(valueNt: 44850.0, deltaTNt: -150.0),
        ),
      ),
    );
    expect(find.text('ΔT: -150 nT'), findsOneWidget);
  });

  testWidgets('AnalogGaugeWidget menjelaskan alasan ΔT belum tersedia', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AnalogGaugeWidget(
            valueNt: 45000.0,
            deltaTUnavailableReason: 'Izin lokasi diperlukan untuk ΔT',
          ),
        ),
      ),
    );

    expect(find.text('ΔT: —'), findsOneWidget);
    expect(find.text('Izin lokasi diperlukan untuk ΔT'), findsOneWidget);
  });
}
