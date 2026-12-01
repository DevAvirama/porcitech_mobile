/// Constantes de configuración de red y endpoints para la API FastAPI de PorciTech.
/// Flutter se comunica exclusivamente con la API REST vía HTTPS (HTTP solo en debug).
class ApiConstants {
  ApiConstants._();

  /// `true` solo en builds debug (`flutter run`); release y profile son `false`.
  static const bool esBuildDebug = !bool.fromEnvironment('dart.vm.product') &&
      !bool.fromEnvironment('dart.vm.profile');

  /// S9: el HTTP en claro solo está permitido en debug. En release/profile el
  /// `network_security_config` de Android lo bloquea, así que la app tampoco
  /// lo propone ni lo acepta en el selector manual de servidor.
  static const bool permiteHttpEnClaro = esBuildDebug;

  /// API de producción (HTTPS detrás de Caddy).
  static const String productionBaseUrl = 'https://api.porcitech.me/api/v1';

  /// API de desarrollo en la LAN (solo tiene sentido en builds debug).
  static const String devLanBaseUrl = 'http://192.168.1.7:8000/api/v1';

  /// Valor de `--dart-define=API_BASE_URL=...` (vacío si no se definió).
  static const String _apiBaseUrlDefinida = String.fromEnvironment('API_BASE_URL');

  /// URL base por defecto: `--dart-define=API_BASE_URL` si se definió; si no,
  /// la API de producción en release/profile y la IP LAN en debug.
  static const String defaultBaseUrl = _apiBaseUrlDefinida != ''
      ? _apiBaseUrlDefinida
      : (esBuildDebug ? devLanBaseUrl : productionBaseUrl);
  static const String localDevBaseUrl = 'http://10.0.2.2:8000/api/v1'; // Emulador Android
  static const String localHostBaseUrl = 'http://127.0.0.1:8000/api/v1'; // Host directo

  /// Timeouts optimizados para redes de campo con latencia moderada.
  static const Duration connectTimeout = Duration(seconds: 15);
  static const Duration receiveTimeout = Duration(seconds: 20);
  static const Duration sendTimeout = Duration(seconds: 20);

  /// D1: `/pesajes/vision` sube una foto y ejecuta el modelo; 60 s de envío y
  /// de respuesta (el resto de endpoints conserva los 20 s).
  static const Duration visionTimeout = Duration(seconds: 60);

  // --- Estado del Sistema ---
  static const String systemStatus = '/status';

  // --- Endpoints de Autenticación y Perfil ---
  static const String loginToken = '/auth/login';
  static const String userProfile = '/auth/me';

  // --- Endpoints de Dashboard ---
  static const String dashboardSummary = '/dashboard/kpis';
  static const String dashboardAlerts = '/dashboard/alerts';
  static const String dashboardRecentActivity = '/dashboard/recent-activity';

  // --- Endpoints de Corrales y Porcinos ---
  static const String porcinos = '/animales';
  static String porcinoById(dynamic id) => '/animales/$id';
  static String porcinoByQr(String codigo) => '/animales/qr/${Uri.encodeComponent(codigo)}';
  static const String lotes = '/corrales';
  static String loteById(dynamic id) => '/corrales/$id';

  // --- Endpoints de Pesaje y Visión Artificial ---
  static const String pesos = '/pesajes/manual';
  static const String iaEstimarPeso = '/pesajes/vision';
  static const String calibracionEstado = '/pesajes/calibracion';
  static const String camaraRtsp = '/pesajes/camara-rtsp';
  static const String capturarEnVivo = '/pesajes/capturar-en-vivo';
  static const String limitesPesaje = '/pesajes/limites';

  /// V6: el peso por visión solo admite vista cenital (desde arriba); las
  /// vistas lateral u oblicua las rechaza el servidor con 422 `vista_no_cenital`.
  static const String anguloVistaCenital = 'cenital';
  static String pesajesPorAnimal(dynamic id) => '/pesajes/animal/$id';
  static String gmdPorCorral(dynamic id) => '/pesajes/corral/$id/gmd';

  // --- Endpoints de Alimentación y Raciones ---
  static const String raciones = '/alimentacion/raciones';

  // --- Endpoints de Inventario y Bodega ---
  static const String inventarioCategorias = '/inventario/categorias';
  static const String inventarioItems = '/inventario/items';
  static const String alertasVencimientoLotes = '/inventario/lotes/alertas-vencimiento';
  static const String inventarioDescuento = '/inventario/movimientos';

  // --- Endpoints de Sanidad, Retiros y Bioseguridad ---
  static const String eventosSanitarios = '/sanidad/tratamientos';
  static const String alertasRetiro = '/sanidad/alertas-retiro';
  static const String bioseguridadProtocolos = '/sanidad/bioseguridad/protocolos';
  static const String bioseguridadEjecuciones = '/sanidad/bioseguridad/ejecuciones';

  // --- Endpoints de Control Reproductivo ---
  static const String eventosReproductivos = '/reproduccion/servicios';
  static String servicioReproductivoById(dynamic id) => '/reproduccion/servicios/$id';
  static const String partos = '/reproduccion/partos';
  static const String destetes = '/reproduccion/destetes';

  // --- Endpoints de Sincronización Offline ---
  static const String syncOfflineQueue = '/pesajes/manual';
}
