import 'package:latlong2/latlong.dart';

class AppConfig {
  const AppConfig._();

  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://tel-iseng.my.id',
  );

  static const String regionalPackSlug = 'magelang-sleman';

  static const String basemapSlug = 'indonesia';

  static const LatLng indonesiaCenter = LatLng(-2.5, 118.0);

  static const Duration syncInterval = Duration(minutes: 3);

  static const Duration requestTimeout = Duration(seconds: 20);
}
