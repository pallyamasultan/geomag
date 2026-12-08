import 'package:material_ui/material_ui.dart';

/// Logo GeoMag (aset Figma `logo_geomag.png`, 1024x1024).
class GeoMagLogo extends StatelessWidget {
  final double size;

  const GeoMagLogo({super.key, this.size = 32});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Image.asset(
        'assets/images/logo_geomag.png',
        width: size,
        height: size,
        fit: BoxFit.contain,
        semanticLabel: 'Logo GeoMag',
      ),
    );
  }
}
