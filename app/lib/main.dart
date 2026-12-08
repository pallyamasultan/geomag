import 'package:material_ui/material_ui.dart';

import 'app_route_observer.dart';
import 'screens/home_screen.dart';
import 'theme/app_theme.dart';

void main() {
  runApp(const GeoMagApp());
}

class GeoMagApp extends StatelessWidget {
  const GeoMagApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'GeoMag',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      themeMode: ThemeMode.light, // Dark mode tidak dikerjakan di Batch 1.
      navigatorObservers: <NavigatorObserver>[appRouteObserver],
      home: const HomeScreen(),
    );
  }
}
