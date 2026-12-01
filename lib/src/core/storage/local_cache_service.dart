import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// Servicio de almacenamiento local y gestión de cola Outbox FIFO Offline-First.
/// Permite trabajar en galpones sin señal, asignar UUID v4 idempotentes (HU32)
/// y sincronizar transacciones al reconectar.
class LocalCacheService {
  final SharedPreferences _prefs;
  static const Uuid _uuid = Uuid();
  Future<void> _queueLock = Future.value();

  LocalCacheService(this._prefs);

  Future<T> _withQueueLock<T>(Future<T> Function() action) {
    final next = _queueLock.then((_) => action(), onError: (_) => action());
    _queueLock = next.then((_) {}, onError: (_) {});
    return next;
  }

  static const String _keyOfflineMode = 'porcitech_offline_mode_enabled';
  static const String _keyTamanoMarcadorCm = 'porcitech_tamano_marcador_cm';

  /// V9: lado del marcador ArUco impreso (cm). Mismo rango que el backend
  /// (`tamano_marcador_cm`: > 1 y <= 100).
  static const double tamanoMarcadorPorDefectoCm = 10.0;

  static bool tamanoMarcadorValido(double cm) => cm.isFinite && cm > 1 && cm <= 100;
  static const String _keyOfflineQueue = 'porcitech_sync_offline_queue';
  static const String _keyCachedAnimals = 'porcitech_cached_animals';
  static const String _keyCachedLotes = 'porcitech_cached_lotes';
  static const String _keyCachedDashboard = 'porcitech_cached_dashboard';
  static const String _keyCachedInventory = 'porcitech_cached_inventory';
  static const String _keyCachedWithdrawals = 'porcitech_cached_withdrawals';
  static const String _keyCachedProtocols = 'porcitech_cached_protocols';
  static const String _keyCachedServices = 'porcitech_cached_services';
  static const String _keyLastCatalogSyncAt = 'porcitech_last_catalog_sync_at';
  static const String _keyLimitesPesaje = 'porcitech_cached_limites_pesaje';

  /// D8: mapa persistente "UUID local → UUID del servidor" de animales y
  /// corrales creados sin conexión. Sustituye a los registros estáticos en
  /// memoria (que se perdían al reiniciar la app sin red).
  static const String _keyIdsServidor = 'porcitech_ids_servidor';
  static const String tipoAnimales = 'animales';
  static const String tipoCorrales = 'corrales';

  /// Claves crudas de SharedPreferences que usa la migración v1 → v2.
  static const String claveColaOffline = _keyOfflineQueue;
  static const String claveAnimales = _keyCachedAnimals;
  static const String claveLotes = _keyCachedLotes;
  static const String claveIdsServidor = _keyIdsServidor;

  /// Inicializador asíncrono para inyección en el árbol de Riverpod.
  static Future<LocalCacheService> init() async {
    final prefs = await SharedPreferences.getInstance();
    return LocalCacheService(prefs);
  }

  // --- Modo Offline Forzado por el Usuario ---
  bool isOfflineModeEnabled() {
    return _prefs.getBool(_keyOfflineMode) ?? false;
  }

  double getTamanoMarcadorCm() {
    final guardado = _prefs.getDouble(_keyTamanoMarcadorCm);
    return guardado != null && tamanoMarcadorValido(guardado)
        ? guardado
        : tamanoMarcadorPorDefectoCm;
  }

  /// Lanza [ArgumentError] si [cm] está fuera de (1, 100].
  Future<void> setTamanoMarcadorCm(double cm) async {
    if (!tamanoMarcadorValido(cm)) {
      throw ArgumentError.value(cm, 'cm', 'debe ser mayor que 1 y como máximo 100');
    }
    await _prefs.setDouble(_keyTamanoMarcadorCm, cm);
  }

  Future<void> setOfflineMode(bool enabled) async {
    await _prefs.setBool(_keyOfflineMode, enabled);
  }

  // --- Fecha de Última Descarga de Catálogo Offline (HU34) ---
  DateTime? getLastCatalogSyncAt() {
    final raw = _prefs.getString(_keyLastCatalogSyncAt);
    if (raw == null || raw.isEmpty) return null;
    return DateTime.tryParse(raw);
  }

  Future<void> setLastCatalogSyncAt(DateTime timestamp) async {
    await _prefs.setString(_keyLastCatalogSyncAt, timestamp.toIso8601String());
  }

  // --- Cola Outbox FIFO Offline (`offline-queue`) ---
  List<Map<String, dynamic>> getOfflineQueue() {
    final rawJson = _prefs.getString(_keyOfflineQueue);
    if (rawJson == null || rawJson.isEmpty) return [];
    try {
      final List<dynamic> list = jsonDecode(rawJson);
      return list.whereType<Map<String, dynamic>>().toList();
    } catch (_) {
      return [];
    }
  }

  /// Estados que ya no se envían: `enviado` y `descartado` (D1: pesaje anulado
  /// en el servidor; queda visible en la cola pero sin reintentos).
  static const Set<String> estadosCerrados = {'enviado', 'descartado'};

  static bool estaCerrado(Map<String, dynamic> item) =>
      estadosCerrados.contains(item['status']?.toString() ?? 'pendiente');

  int getPendingSyncCount() {
    return getOfflineQueue().where((item) => !estaCerrado(item)).length;
  }

  Future<String> enqueueSyncItem({
    required String endpoint,
    required String method,
    required Map<String, dynamic> payload,
    required String description,
    String? filePath,
  }) {
    return _withQueueLock(() async {
      final queue = getOfflineQueue();
      final eventUuid = _uuid.v4();
      final enrichedPayload = Map<String, dynamic>.from(payload);
      // D1: se respeta el `id_local` fijado al capturar (mismo valor que en el
      // intento en línea), para que el servidor reconozca un reenvío.
      enrichedPayload.putIfAbsent('id_local', () => eventUuid);

      final item = <String, dynamic>{
        'id': eventUuid,
        'idLocal': enrichedPayload['id_local'].toString(),
        'endpoint': endpoint,
        'method': method,
        'payload': enrichedPayload,
        'description': description,
        'status': 'pendiente',
        'errorMessage': null,
        'retryCount': 0,
        if (filePath != null && filePath.isNotEmpty) 'filePath': filePath,
        'createdAt': DateTime.now().toIso8601String(),
      };
      queue.add(item);
      await _prefs.setString(_keyOfflineQueue, jsonEncode(queue));
      return eventUuid;
    });
  }

  Future<void> updateSyncItem(
    String id, {
    String? status,
    String? errorMessage,
    bool clearError = false,
    int? retryCount,
    Map<String, dynamic>? payloadOverride,
  }) {
    return _withQueueLock(() async {
      final queue = getOfflineQueue();
      final updated = queue.map((item) {
        if (item['id']?.toString() == id) {
          final copy = Map<String, dynamic>.from(item);
          if (status != null) copy['status'] = status;
          if (clearError) {
            copy['errorMessage'] = null;
          } else if (errorMessage != null) {
            copy['errorMessage'] = errorMessage;
          }
          if (retryCount != null) copy['retryCount'] = retryCount;
          if (payloadOverride != null) copy['payload'] = payloadOverride;
          return copy;
        }
        return item;
      }).toList();
      await _prefs.setString(_keyOfflineQueue, jsonEncode(updated));
    });
  }

  Future<void> markSyncItemForRetry(String id) async {
    await updateSyncItem(id, status: 'pendiente', clearError: true);
  }

  Future<void> removeSyncItem(String id) {
    return _withQueueLock(() async {
      final queue = getOfflineQueue();
      queue.removeWhere((item) => item['id']?.toString() == id);
      await _prefs.setString(_keyOfflineQueue, jsonEncode(queue));
    });
  }

  Future<void> clearSentSyncItems() {
    return _withQueueLock(() async {
      final queue = getOfflineQueue();
      queue.removeWhere((item) => item['status']?.toString() == 'enviado');
      await _prefs.setString(_keyOfflineQueue, jsonEncode(queue));
    });
  }

  Future<void> clearOfflineQueue() {
    return _withQueueLock(() async {
      await _prefs.remove(_keyOfflineQueue);
    });
  }

  // --- Identidad local → servidor (D8) ---
  Map<String, String> _idsServidor(String tipo) {
    final raw = getCachedJson(_keyIdsServidor);
    if (raw is Map && raw[tipo] is Map) {
      return (raw[tipo] as Map).map(
        (k, v) => MapEntry(k.toString(), v.toString()),
      );
    }
    return <String, String>{};
  }

  /// Registra que el registro local [refLocal] ya existe en el servidor como
  /// [uuidServidor] ([tipo] es [tipoAnimales] o [tipoCorrales]).
  Future<void> registrarUuidServidor({
    required String tipo,
    required String refLocal,
    required String uuidServidor,
  }) async {
    if (refLocal.isEmpty || uuidServidor.isEmpty) return;
    final raw = getCachedJson(_keyIdsServidor);
    final todo = raw is Map
        ? raw.map((k, v) => MapEntry(k.toString(), v))
        : <String, dynamic>{};
    final mapa = _idsServidor(tipo)..[refLocal] = uuidServidor;
    todo[tipo] = mapa;
    await cacheJson(_keyIdsServidor, todo);
  }

  Map<String, dynamic>? _buscarEnCache(String key, String ref) {
    final cached = getCachedJson(key);
    if (cached is! List) return null;
    for (final m in cached.whereType<Map<String, dynamic>>()) {
      if (m['id']?.toString() == ref ||
          m['local_ref']?.toString() == ref ||
          m['uuid']?.toString() == ref) {
        return m;
      }
    }
    return null;
  }

  /// `true` si hay un alta (`POST` a [endpointAlta]) sin enviar cuyo
  /// `_local_*_ref` es [ref].
  bool _altaPendienteEnCola(String endpointAlta, String refKey, String ref) {
    return getOfflineQueue().any((item) {
      if (estaCerrado(item)) return false;
      if (item['endpoint']?.toString() != endpointAlta) return false;
      final p = item['payload'];
      return p is Map && p[refKey]?.toString() == ref;
    });
  }

  String? _resolverUuidServidor({
    required String tipo,
    required String cacheKey,
    required String endpointAlta,
    required String refKey,
    required String? ref,
    required bool asumirServidor,
  }) {
    if (ref == null || ref.trim().isEmpty) return null;
    final mapeado = _idsServidor(tipo)[ref];
    if (mapeado != null && mapeado.isNotEmpty) return mapeado;
    final enCache = _buscarEnCache(cacheKey, ref);
    if (enCache != null) {
      final uuid = enCache['uuid']?.toString();
      return (uuid != null && uuid.isNotEmpty) ? uuid : null;
    }
    if (_altaPendienteEnCola(endpointAlta, refKey, ref)) return null;
    // D8: todo id es el UUID del servidor o un UUID local conocido por la
    // caché, la cola o el mapa; si no es local, es el del servidor.
    return asumirServidor ? ref : null;
  }

  /// UUID del servidor del animal identificado por [ref] (su UUID del servidor
  /// o su UUID local). Devuelve `null` si el animal se creó sin conexión y el
  /// servidor aún no lo conoce. Con [asumirServidor] en `false` (sincronizador)
  /// una referencia desconocida también devuelve `null`.
  String? resolverUuidServidorAnimal(String? ref, {bool asumirServidor = true}) =>
      _resolverUuidServidor(
        tipo: tipoAnimales,
        cacheKey: _keyCachedAnimals,
        endpointAlta: '/animales',
        refKey: '_local_animal_ref',
        ref: ref,
        asumirServidor: asumirServidor,
      );

  /// UUID del servidor del corral identificado por [ref], o `null` (ver
  /// [resolverUuidServidorAnimal]).
  String? resolverUuidServidorCorral(String? ref, {bool asumirServidor = true}) =>
      _resolverUuidServidor(
        tipo: tipoCorrales,
        cacheKey: _keyCachedLotes,
        endpointAlta: '/corrales',
        refKey: '_local_corral_ref',
        ref: ref,
        asumirServidor: asumirServidor,
      );

  /// UUID del servidor del corral asignado al animal [refAnimal], o `null`.
  String? resolverCorralUuidDeAnimal(String? refAnimal) {
    if (refAnimal == null || refAnimal.trim().isEmpty) return null;
    final m = _buscarEnCache(_keyCachedAnimals, refAnimal);
    if (m == null) return null;
    final corral = m['corral_id']?.toString();
    if (corral != null && corral.isNotEmpty) return corral;
    return resolverUuidServidorCorral(
      m['lote_id']?.toString(),
      asumirServidor: false,
    );
  }

  // --- Caché de Registros Locales (Expedientes, Lotes, Inventario, Sanidad) ---
  Future<void> cacheJson(String key, dynamic data) async {
    await _prefs.setString(key, jsonEncode(data));
  }

  dynamic getCachedJson(String key) {
    final raw = _prefs.getString(key);
    if (raw == null) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  String get keyCachedAnimals => _keyCachedAnimals;
  String get keyCachedLotes => _keyCachedLotes;
  String get keyCachedDashboard => _keyCachedDashboard;
  String get keyCachedInventory => _keyCachedInventory;
  String get keyCachedWithdrawals => _keyCachedWithdrawals;
  String get keyCachedProtocols => _keyCachedProtocols;
  String get keyCachedServices => _keyCachedServices;
  String get keyLimitesPesaje => _keyLimitesPesaje;
}
