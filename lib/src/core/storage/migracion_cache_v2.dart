import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../constants/api_constants.dart';
import 'local_cache_service.dart';

/// Resumen de una ejecución de [MigracionCacheV2].
class ResultadoMigracionV2 {
  /// `false` si el esquema ya estaba en v2 y no se transformó nada.
  final bool ejecutada;
  final int lotesMigrados;
  final int animalesMigrados;

  /// Elementos de la cola cuya referencia antigua se resolvió al UUID del servidor.
  final int itemsResueltosServidor;

  /// Elementos cuya referencia antigua pasó a `_local_*_ref` (UUID local).
  final int itemsConReferenciaLocal;

  /// Elementos con una referencia irresoluble (quedan en `error`, sin borrar).
  final int itemsEnError;

  /// `true` si `porcitech_sync_offline_queue_v1_backup` sigue guardado.
  final bool respaldoConservado;

  const ResultadoMigracionV2({
    required this.ejecutada,
    this.lotesMigrados = 0,
    this.animalesMigrados = 0,
    this.itemsResueltosServidor = 0,
    this.itemsConReferenciaLocal = 0,
    this.itemsEnError = 0,
    required this.respaldoConservado,
  });

  @override
  String toString() =>
      'ResultadoMigracionV2(ejecutada: $ejecutada, lotes: $lotesMigrados, '
      'animales: $animalesMigrados, servidor: $itemsResueltosServidor, '
      'local: $itemsConReferenciaLocal, error: $itemsEnError, '
      'respaldo: $respaldoConservado)';
}

/// D8 (M-09): migración única de la caché y la cola offline del esquema v1
/// (identidad `int` de 32 bits derivada de los 8 primeros hex del UUID o del
/// *epoch* de creación) al esquema v2 (identidad UUID en texto).
///
/// Se ejecuta en el arranque, antes de crear `SyncNotifier`, y queda protegida
/// por `porcitech_cache_schema_version`:
/// - guarda la cola v1 literal en `porcitech_sync_offline_queue_v1_backup`, que
///   solo se borra cuando ya no queda ningún elemento v1 pendiente;
/// - caché de corrales/animales: si el registro ya tiene UUID del servidor,
///   ese UUID pasa a ser su `id`; si se creó sin conexión, recibe un UUID v4
///   local (`id` = `local_ref`) y conserva el entero en `legacy_int_id`;
/// - cola: `_local_animal_id`/`_local_corral_id` se resuelven al UUID del
///   servidor (`id_cerdo`, `animal_id`, `hembra_id`, `corral_id`...) o pasan a
///   `_local_animal_ref`/`_local_corral_ref` con el UUID local. Nunca se tocan
///   `id_local` ni los elementos `enviado`. Una referencia ambigua (p. ej. dos
///   UUID con los mismos 8 primeros hex) o inexistente no se borra: el
///   elemento queda en `error` con un mensaje visible.
class MigracionCacheV2 {
  static const String claveVersion = 'porcitech_cache_schema_version';
  static const String claveRespaldoCola =
      'porcitech_sync_offline_queue_v1_backup';
  static const int versionActual = 2;

  static const String _legacyAnimal = '_local_animal_id';
  static const String _legacyCorral = '_local_corral_id';
  static const String _refAnimal = '_local_animal_ref';
  static const String _refCorral = '_local_corral_ref';
  // Traza del entero v1 en las altas migradas (se elimina al enviar, como
  // todo `_local_*`); permite que repetir la migración dé el mismo resultado.
  static const String _trazaAnimal = '_local_animal_legacy_id';
  static const String _trazaCorral = '_local_corral_legacy_id';

  final SharedPreferences _prefs;
  final String Function() _nuevoUuid;

  MigracionCacheV2(this._prefs, {String Function()? generarUuid})
      : _nuevoUuid = generarUuid ?? const Uuid().v4;

  /// Ejecuta la migración si el esquema guardado es anterior a v2. Siempre
  /// revisa si el respaldo de la cola v1 ya se puede borrar.
  Future<ResultadoMigracionV2> ejecutar() async {
    final version = _prefs.getInt(claveVersion) ?? 1;
    if (version >= versionActual) {
      final conservado = await _limpiarRespaldoSiProcede();
      return ResultadoMigracionV2(
        ejecutada: false,
        respaldoConservado: conservado,
      );
    }

    // 1. Respaldo literal de la cola v1 (nunca se sobrescribe uno existente).
    final colaRaw = _prefs.getString(LocalCacheService.claveColaOffline);
    if (colaRaw != null &&
        _hayElementosV1Pendientes(colaRaw) &&
        !_prefs.containsKey(claveRespaldoCola)) {
      await _prefs.setString(claveRespaldoCola, colaRaw);
    }

    final lotes = _leerLista(LocalCacheService.claveLotes);
    final animales = _leerLista(LocalCacheService.claveAnimales);
    final cola = colaRaw == null ? null : _decodificarLista(colaRaw);

    // 2. Identidad de la caché: UUID del servidor o UUID v4 local.
    final lotesMigrados = lotes == null ? 0 : _migrarIdentidades(lotes);
    final animalesMigrados = animales == null ? 0 : _migrarIdentidades(animales);

    final indiceCorrales = _IndiceLegacy.desdeCache(lotes ?? const []);
    final indiceAnimales = _IndiceLegacy.desdeCache(animales ?? const []);

    // 3. Identidad propia de las altas en cola (POST /corrales y /animales).
    if (cola != null) {
      _asignarRefsPropias(cola, '/corrales', _legacyCorral, _refCorral,
          _trazaCorral, indiceCorrales);
      _asignarRefsPropias(cola, '/animales', _legacyAnimal, _refAnimal,
          _trazaAnimal, indiceAnimales);
    }

    // 4. Corral de cada animal en caché (`lote` int → `lote_id` UUID).
    if (animales != null) {
      for (final a in animales) {
        if (!a.containsKey('lote')) continue;
        final legacyLote = a.remove('lote');
        final corral = _texto(a['corral_id']);
        if (corral != null) {
          a['lote_id'] = corral;
          continue;
        }
        final n = _enteroLegacy(legacyLote);
        final destino = n == null ? null : indiceCorrales.resolver(n);
        if (destino?.uuidServidor != null) {
          a['corral_id'] = destino!.uuidServidor;
          a['lote_id'] = destino.uuidServidor;
        } else {
          a['lote_id'] = destino?.refLocal ?? '';
        }
      }
    }

    // 5. Referencias de la cola.
    var resueltosServidor = 0;
    var conRefLocal = 0;
    var enError = 0;
    if (cola != null) {
      for (final item in cola) {
        if (_estado(item) == 'enviado') continue;
        final payload = item['payload'];
        if (payload is! Map<String, dynamic>) continue;
        final endpoint = item['endpoint']?.toString() ?? '';
        // Alimentación v1 ponía el entero local directamente en corral_id.
        final corralRacionV1 = _idCorralRacionV1(endpoint, payload);
        if (corralRacionV1 != null) {
          payload.remove('corral_id');
          payload[_legacyCorral] = corralRacionV1;
        }
        final errores = <String>[];
        var aServidor = false;
        var aLocal = false;

        if (payload.containsKey(_legacyCorral) &&
            !_esAlta(endpoint, '/corrales')) {
          final r = _resolverReferencia(
            payload: payload,
            legacyKey: _legacyCorral,
            refKey: _refCorral,
            camposDestino: _camposCorral(endpoint),
            indice: indiceCorrales,
          );
          if (r == _Resolucion.servidor) aServidor = true;
          if (r == _Resolucion.local) aLocal = true;
          if (r == _Resolucion.irresoluble) {
            errores.add(
              'el corral (referencia antigua #${payload[_legacyCorral]})',
            );
          }
        }
        if (payload.containsKey(_legacyAnimal) &&
            !_esAlta(endpoint, '/animales')) {
          final r = _resolverReferencia(
            payload: payload,
            legacyKey: _legacyAnimal,
            refKey: _refAnimal,
            camposDestino: _camposAnimal(endpoint),
            indice: indiceAnimales,
          );
          if (r == _Resolucion.servidor) aServidor = true;
          if (r == _Resolucion.local) aLocal = true;
          if (r == _Resolucion.irresoluble) {
            errores.add(
              'el animal (referencia antigua #${payload[_legacyAnimal]})',
            );
          }
        }

        if (errores.isNotEmpty) {
          enError++;
          item['status'] = 'error';
          item['errorMessage'] = mensajeReferenciaIrresoluble(errores);
        } else if (aLocal) {
          conRefLocal++;
        } else if (aServidor) {
          resueltosServidor++;
        }
      }
    }

    // 6. Persistencia (la versión se escribe al final: si algo se interrumpe,
    //    la migración se repite y es idempotente).
    if (lotes != null) {
      await _prefs.setString(LocalCacheService.claveLotes, jsonEncode(lotes));
    }
    if (animales != null) {
      await _prefs.setString(
          LocalCacheService.claveAnimales, jsonEncode(animales));
    }
    if (cola != null) {
      await _prefs.setString(
          LocalCacheService.claveColaOffline, jsonEncode(cola));
    }
    final conservado = await _limpiarRespaldoSiProcede();
    await _prefs.setInt(claveVersion, versionActual);

    return ResultadoMigracionV2(
      ejecutada: true,
      lotesMigrados: lotesMigrados,
      animalesMigrados: animalesMigrados,
      itemsResueltosServidor: resueltosServidor,
      itemsConReferenciaLocal: conRefLocal,
      itemsEnError: enError,
      respaldoConservado: conservado,
    );
  }

  /// Mensaje visible en la cola para un elemento que no se pudo migrar.
  static String mensajeReferenciaIrresoluble(List<String> que) =>
      'Tras actualizar la app no se pudo identificar ${que.join(' ni ')} '
      'de este registro, así que no se enviará. Revise el animal o corral y '
      'regístrelo de nuevo; el original se conserva en el respaldo de la cola.';

  // ---------------------------------------------------------------------------

  /// Borra el respaldo si la cola ya no tiene elementos v1 pendientes.
  /// Devuelve `true` si el respaldo sigue guardado.
  Future<bool> _limpiarRespaldoSiProcede() async {
    if (!_prefs.containsKey(claveRespaldoCola)) return false;
    final colaRaw = _prefs.getString(LocalCacheService.claveColaOffline);
    if (colaRaw != null && _hayElementosV1Pendientes(colaRaw)) return true;
    await _prefs.remove(claveRespaldoCola);
    return false;
  }

  /// `true` si algún elemento no enviado conserva una referencia entera v1, o
  /// si la cola no se puede leer (en ese caso el respaldo no se toca).
  bool _hayElementosV1Pendientes(String colaRaw) {
    final cola = _decodificarLista(colaRaw);
    if (cola == null) return true;
    return cola.any((item) {
      if (_estado(item) == 'enviado') return false;
      final p = item['payload'];
      return p is Map<String, dynamic> &&
          (p.containsKey(_legacyAnimal) ||
              p.containsKey(_legacyCorral) ||
              _idCorralRacionV1(item['endpoint']?.toString() ?? '', p) != null);
    });
  }

  /// Corrales/animales de la caché con `id` entero (v1) pasan a UUID.
  int _migrarIdentidades(List<Map<String, dynamic>> registros) {
    var migrados = 0;
    for (final m in registros) {
      final legacy = _enteroLegacy(m['id']);
      if (legacy == null) continue; // ya es v2 (UUID en texto)
      final uuidServidor = _texto(m['uuid']);
      m['legacy_int_id'] = legacy;
      m['uuid'] = uuidServidor;
      if (uuidServidor != null) {
        m['id'] = uuidServidor;
      } else {
        final ref = _texto(m['local_ref']) ?? _nuevoUuid();
        m['local_ref'] = ref;
        m['id'] = ref;
      }
      migrados++;
    }
    return migrados;
  }

  /// Las altas en cola (`/corrales`, `/animales`) reciben su `_local_*_ref`.
  /// Si en la caché hay un único registro local con el mismo entero, comparten
  /// UUID local; si no, el alta recibe uno nuevo. Después, cada alta se agrega
  /// como candidata de su entero (salvo que la caché ya tenga ese registro con
  /// UUID del servidor).
  void _asignarRefsPropias(
    List<Map<String, dynamic>> cola,
    String endpointAlta,
    String legacyKey,
    String refKey,
    String trazaKey,
    _IndiceLegacy indice,
  ) {
    for (final item in cola) {
      if (_estado(item) == 'enviado') continue;
      if (!_esAlta(item['endpoint']?.toString() ?? '', endpointAlta)) continue;
      final payload = item['payload'];
      if (payload is! Map<String, dynamic>) continue;

      if (payload.containsKey(legacyKey)) {
        final n = _enteroLegacy(payload[legacyKey]);
        final enCache = n == null ? const <_Destino>[] : indice.locales(n);
        final ref = (enCache.length == 1 && enCache.first.refLocal != null)
            ? enCache.first.refLocal!
            : _nuevoUuid();
        payload.remove(legacyKey);
        payload[refKey] = ref;
        if (n != null) payload[trazaKey] = n;
      }

      final n = _enteroLegacy(payload[trazaKey]);
      final ref = _texto(payload[refKey]);
      if (n == null || ref == null) continue;
      final enCache = indice.locales(n);
      final yaEnServidor =
          enCache.length == 1 && enCache.first.uuidServidor != null;
      if (!yaEnServidor) indice.agregarAltaEnCola(n, ref);
    }
  }

  _Resolucion _resolverReferencia({
    required Map<String, dynamic> payload,
    required String legacyKey,
    required String refKey,
    required List<String> camposDestino,
    required _IndiceLegacy indice,
  }) {
    // Ya resuelta en v1 (el sincronizador hacía putIfAbsent sin borrar la clave).
    if (camposDestino.any((c) => _texto(payload[c]) != null)) {
      payload.remove(legacyKey);
      return _Resolucion.servidor;
    }
    final n = _enteroLegacy(payload[legacyKey]);
    final destino = n == null ? null : indice.resolver(n);
    if (destino == null) return _Resolucion.irresoluble;
    payload.remove(legacyKey);
    if (destino.uuidServidor != null) {
      for (final c in camposDestino) {
        payload[c] = destino.uuidServidor;
      }
      return _Resolucion.servidor;
    }
    payload[refKey] = destino.refLocal;
    return _Resolucion.local;
  }

  static bool _esAlta(String endpoint, String alta) =>
      endpoint == alta || endpoint == '/api/v1$alta';

  static int? _idCorralRacionV1(
    String endpoint,
    Map<String, dynamic> payload,
  ) =>
      _esAlta(endpoint, ApiConstants.raciones)
          ? _enteroLegacy(payload['corral_id'])
          : null;

  static List<String> _camposAnimal(String endpoint) {
    if (endpoint.contains('/pesajes')) return const ['id_cerdo'];
    if (endpoint.contains('/sanidad')) return const ['animal_id'];
    if (endpoint.contains('/reproduccion')) return const ['hembra_id'];
    return const ['animal_id'];
  }

  static List<String> _camposCorral(String endpoint) {
    if (endpoint.contains('/reproduccion/partos')) {
      return const ['corral_id', 'corral_maternidad_id'];
    }
    if (endpoint.contains('/reproduccion/destetes')) {
      return const ['corral_id', 'corral_destino_id'];
    }
    return const ['corral_id'];
  }

  List<Map<String, dynamic>>? _leerLista(String clave) {
    final raw = _prefs.getString(clave);
    if (raw == null) return null;
    return _decodificarLista(raw);
  }

  static List<Map<String, dynamic>>? _decodificarLista(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return null;
      return decoded
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
    } catch (_) {
      return null;
    }
  }

  static String _estado(Map<String, dynamic> item) =>
      item['status']?.toString() ?? 'pendiente';

  static String? _texto(dynamic raw) {
    final v = raw?.toString().trim();
    return (v == null || v.isEmpty) ? null : v;
  }

  /// Entero v1 guardado como `int` o como texto numérico; `null` si es UUID.
  static int? _enteroLegacy(dynamic raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }
}

/// Algoritmo v1 que convertía un UUID en el `int` mostrado por la UI (los 8
/// primeros hex). Solo existe aquí para reconocer referencias antiguas; dos
/// UUID con el mismo prefijo dan el mismo entero, por eso la resolución
/// descarta los enteros ambiguos.
int _parseNumericId(dynamic rawId, {int fallback = 1}) {
  if (rawId is int) return rawId;
  if (rawId != null) {
    final idStr = rawId.toString().trim();
    final asInt = int.tryParse(idStr);
    if (asInt != null) return asInt;
    final hexClean = idStr.replaceAll('-', '');
    if (hexClean.length >= 8) {
      return int.tryParse(hexClean.substring(0, 8), radix: 16) ??
          idStr.hashCode.abs();
    } else if (idStr.isNotEmpty) {
      return idStr.hashCode.abs();
    }
  }
  return fallback;
}

enum _Resolucion { servidor, local, irresoluble }

class _Destino {
  final String? uuidServidor;
  final String? refLocal;

  /// Identidad del candidato (para no contar dos veces el mismo registro).
  final String clave;

  const _Destino({this.uuidServidor, this.refLocal, required this.clave});
}

/// Candidatos v2 para cada entero v1: registros de la caché con ese
/// `legacy_int_id`, registros del servidor cuyo UUID da ese entero con el
/// algoritmo v1 y altas en cola sin registro en caché.
class _IndiceLegacy {
  final Map<int, List<_Destino>> _locales = {};
  final Map<int, List<_Destino>> _porHash = {};
  final Map<int, List<_Destino>> _altasEnCola = {};

  _IndiceLegacy.desdeCache(List<Map<String, dynamic>> registros) {
    for (var i = 0; i < registros.length; i++) {
      final m = registros[i];
      final uuid = MigracionCacheV2._texto(m['uuid']);
      final ref = MigracionCacheV2._texto(m['local_ref']);
      final refLocal =
          uuid == null ? (ref ?? MigracionCacheV2._texto(m['id'])) : ref;
      final destino = _Destino(
        uuidServidor: uuid,
        refLocal: refLocal,
        // Un alta en cola con el mismo UUID local es el mismo registro.
        clave: refLocal != null ? 'ref:$refLocal' : 'cache:$i',
      );
      final legacy = MigracionCacheV2._enteroLegacy(m['legacy_int_id']);
      if (legacy != null) {
        _locales.putIfAbsent(legacy, () => []).add(destino);
      }
      if (uuid != null) {
        _porHash.putIfAbsent(_parseNumericId(uuid), () => []).add(destino);
      }
    }
  }

  List<_Destino> locales(int n) => _locales[n] ?? const [];

  void agregarAltaEnCola(int n, String ref) {
    _altasEnCola
        .putIfAbsent(n, () => [])
        .add(_Destino(refLocal: ref, clave: 'ref:$ref'));
  }

  /// Destino único para [n], o `null` si no hay ninguno o es ambiguo.
  _Destino? resolver(int n) {
    final candidatos = <String, _Destino>{};
    for (final d in [
      ...?_locales[n],
      ...?_porHash[n],
      ...?_altasEnCola[n],
    ]) {
      candidatos[d.clave] = d;
    }
    return candidatos.length == 1 ? candidatos.values.first : null;
  }
}
