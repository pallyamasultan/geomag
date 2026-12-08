import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geomag/widgets/live_waveform_chart.dart';

void main() {
  testWidgets(
    'LiveWaveformChart menampilkan judul, badge LIVE, dan metrik Fluktuasi',
    (tester) async {
      final history = [44000.0, 44200.0, 45100.0, 46500.0, 44800.0];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: LiveWaveformChart(historyNt: history)),
        ),
      );

      expect(find.text('Fluktuasi Real-Time'), findsOneWidget);
      expect(find.text('LIVE'), findsOneWidget);
      expect(find.text('Sekarang'), findsOneWidget);
      expect(find.textContaining('Buffer 100 Hz'), findsOneWidget);
      expect(find.textContaining('Rentang'), findsOneWidget);
      expect(find.textContaining('Simpangan Δ'), findsOneWidget);
      expect(find.text('44.800 µT'), findsOneWidget); // sekarang live
    },
  );
}
