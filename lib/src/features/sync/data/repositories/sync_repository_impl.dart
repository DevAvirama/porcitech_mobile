import 'package:fpdart/fpdart.dart';
import 'package:porcitech_mobile/src/core/errors/exceptions.dart';
import 'package:porcitech_mobile/src/core/errors/failures.dart';
import 'package:porcitech_mobile/src/core/storage/local_cache_service.dart';
import 'package:porcitech_mobile/src/features/animals/data/models/lote_model.dart';
import 'package:porcitech_mobile/src/features/animals/data/models/porcino_model.dart';
import 'package:porcitech_mobile/src/features/sync/data/datasources/sync_remote_datasource.dart';
import 'package:porcitech_mobile/src/features/sync/domain/entities/sync_item_entity.dart';
import 'package:porcitech_mobile/src/features/sync/domain/repositories/sync_repository.dart';

class SyncRepositoryImpl implements SyncRepository {
  final SyncRemoteDataSource remoteDataSource;
  final LocalCacheService cacheService;

  SyncRepositoryImpl({
    required this.remoteDataSource,
    required this.cacheService,
  });

  @override
  List<SyncItemEntity> getPendingQueue() {
    final raw = cacheService.getOfflineQueue();
    return raw.map((item) {
      final rawId = item['id']?.toString() ?? '';
      return SyncItemEntity(
        id: rawId,
        idLocal: item['idLocal']?.toString() ?? rawId,
        endpoint: item['endpoint']?.toString() ?? '',
        method: item['method']?.toString() ?? 'POST',
        payload: (item['payload'] is Map<String, dynamic>)
            ? item['payload'] as Map<String, dynamic>
            : {},
        description: item['description']?.toString() ?? 'Transacción en corral',
        status: SyncItemStatus.fromString(item['status']?.toString()),
        errorMessage: item['errorMessage']?.toString(),
        retryCount: (item['retryCount'] as num?)?.toInt() ?? 0,
        filePath: item['filePath']?.toString(),
        createdAt: DateTime.tryParse(item['createdAt']?.toString() ?? '') ?? DateTime.now(),
      );
    }).toList();
  }

  static const String _refAnimal = '_local_animal_ref';
  static const String _refCorral = '_local_corral_ref';
  static const String _legacyAnimal = '_local_animal_id';
  static const String _legacyCorral = '_local_corral_id';

  /// Mensaje visible para una foto encolada antes de la V6 con vista lateral
  /// u oblicua: no se reescribe como cenital, se informa al operario.
  static const String mensajeVistaNoCenital =
      'El servidor solo calcula el peso con fotos en vista cenital. Esta foto '
      'se tomó en vista lateral u oblicua: repita la foto desde arriba, con el '
      'cerdo completo y el lomo de frente a la cámara, y elimine este registro.';

  /// Valores de `angulo_vista` que el servidor rechaza (`ALIAS_VISTA_NO_CENITAL`).
  static const Set<String> _vistasNoCenitales = {
    'lateral', 'perfil', 'side', 'oblicuo', '3/4', 'tres_cuartos', 'diagonal', 'libre',
  };

  /// `true` si el elemento es una foto de visión con vista no cenital.
  static bool esFotoNoCenital(Map<String, dynamic> item) {
    final payload = item['payload'];
    if (payload is! Map) return false;
    if (!(item['endpoint']?.toString() ?? '').contains('/pesajes/vision')) {
      return false;
    }
    final vista = payload['angulo_vista']?.toString().trim().toLowerCase();
    return vista != null && _vistasNoCenitales.contains(vista);
  }

  /// D1: el servidor ya tenía ese `id_local` y devolvió el registro previo.
  static const String mensajeYaRegistrado =
      'Ya estaba registrado en el servidor (reenvío reconocido, sin duplicar).';

  /// D1: `404 pesaje_anulado`; el elemento queda `descartado`.
  static const String mensajePesajeAnulado =
      'Este pesaje fue anulado en el servidor y no se vuelve a enviar.';

  static bool _esAlta(String endpoint, String alta) =>
      endpoint == alta || endpoint == '/api/v1$alta';

  /// Resuelve las referencias `_local_*_ref` del elemento a UUID del servidor
  /// (D8). Devuelve el elemento (el mismo objeto si no cambió) y, si alguna
  /// referencia aún no se puede resolver, el mensaje de error visible; en ese
  /// caso el elemento no debe enviarse.
  ({Map<String, dynamic> item, String? error}) _resolvePendingRefs(
    Map<String, dynamic> item,
  ) {
    final payload = item['payload'] is Map<String, dynamic>
        ? Map<String, dynamic>.from(item['payload'] as Map<String, dynamic>)
        : <String, dynamic>{};
    final endpoint = item['endpoint']?.toString() ?? '';

    // Referencia entera v1 que la migración no pudo resolver: no se envía.
    if (payload.containsKey(_legacyAnimal) || payload.containsKey(_legacyCorral)) {
      return (
        item: item,
        error: item['errorMessage']?.toString() ??
            'Registro anterior a la actualización con una referencia que no '
                'se pudo identificar. Revíselo y regístrelo de nuevo.',
      );
    }

    bool changed = false;
    final errores = <String>[];

    final corralRef = payload[_refCorral]?.toString();
    if (corralRef != null && !_esAlta(endpoint, '/corrales')) {
      final uuid = cacheService.resolverUuidServidorCorral(
        corralRef,
        asumirServidor: false,
      );
      if (uuid == null) {
        errores.add('el corral creado sin conexión');
      } else {
        payload.putIfAbsent('corral_id', () => uuid);
        if (endpoint.contains('/reproduccion/partos')) {
          payload.putIfAbsent('corral_maternidad_id', () => uuid);
        }
        if (endpoint.contains('/reproduccion/destetes')) {
          payload.putIfAbsent('corral_destino_id', () => uuid);
        }
        payload.remove(_refCorral);
        changed = true;
      }
    }

    final animalRef = payload[_refAnimal]?.toString();
    if (animalRef != null && !_esAlta(endpoint, '/animales')) {
      final uuid = cacheService.resolverUuidServidorAnimal(
        animalRef,
        asumirServidor: false,
      );
      if (uuid == null) {
        errores.add('el animal creado sin conexión');
      } else {
        if (endpoint.contains('/pesajes')) {
          payload.putIfAbsent('id_cerdo', () => uuid);
        } else if (endpoint.contains('/sanidad')) {
          payload.putIfAbsent('animal_id', () => uuid);
        } else if (endpoint.contains('/reproduccion')) {
          payload.putIfAbsent('hembra_id', () => uuid);
        } else {
          payload.putIfAbsent('animal_id', () => uuid);
        }
        payload.remove(_refAnimal);
        changed = true;
      }
    }

    final resolved = changed ? {...item, 'payload': payload} : item;
    if (errores.isEmpty) return (item: resolved, error: null);
    return (
      item: resolved,
      error: 'Aún no se puede enviar: ${errores.join(' y ')} todavía no '
          'existe en el servidor. Sincronice primero su registro (debe estar '
          'antes en la cola) y vuelva a intentar.',
    );
  }

  /// Tras crear en el servidor un corral o animal dado de alta sin conexión,
  /// guarda la relación "UUID local → UUID del servidor" y actualiza la caché.
  Future<void> _captureCreatedUuids(
    Map<String, dynamic> item,
    dynamic responseData,
  ) async {
    if (responseData is! Map<String, dynamic>) return;
    final serverUuid = responseData['id']?.toString();
    if (serverUuid == null || serverUuid.isEmpty) return;
    final payload = item['payload'] is Map<String, dynamic>
        ? item['payload'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final endpoint = item['endpoint']?.toString() ?? '';

    if (_esAlta(endpoint, '/corrales')) {
      final localRef = payload[_refCorral]?.toString();
      if (localRef == null || localRef.isEmpty) return;
      await cacheService.registrarUuidServidor(
        tipo: LocalCacheService.tipoCorrales,
        refLocal: localRef,
        uuidServidor: serverUuid,
      );
      final cachedLotes = cacheService.getCachedJson(cacheService.keyCachedLotes);
      if (cachedLotes is List) {
        final updated = cachedLotes.whereType<Map<String, dynamic>>().map((m) {
          if (m['id']?.toString() == localRef ||
              m['local_ref']?.toString() == localRef) {
            return {...m, 'id': serverUuid, 'uuid': serverUuid, 'local_ref': localRef};
          }
          return m;
        }).toList();
        await cacheService.cacheJson(cacheService.keyCachedLotes, updated);
      }
      final cachedAnimals = cacheService.getCachedJson(cacheService.keyCachedAnimals);
      if (cachedAnimals is List) {
        final updated = cachedAnimals.whereType<Map<String, dynamic>>().map((m) {
          if (m['lote_id']?.toString() == localRef) {
            return {...m, 'lote_id': serverUuid, 'corral_id': serverUuid};
          }
          return m;
        }).toList();
        await cacheService.cacheJson(cacheService.keyCachedAnimals, updated);
      }
    } else if (_esAlta(endpoint, '/animales')) {
      final localRef = payload[_refAnimal]?.toString();
      if (localRef == null || localRef.isEmpty) return;
      await cacheService.registrarUuidServidor(
        tipo: LocalCacheService.tipoAnimales,
        refLocal: localRef,
        uuidServidor: serverUuid,
      );
      final serverCorralUuid = responseData['corral_id']?.toString();
      final cachedAnimals = cacheService.getCachedJson(cacheService.keyCachedAnimals);
      if (cachedAnimals is List) {
        final updated = cachedAnimals.whereType<Map<String, dynamic>>().map((m) {
          if (m['id']?.toString() == localRef ||
              m['local_ref']?.toString() == localRef) {
            return {
              ...m,
              'id': serverUuid,
              'uuid': serverUuid,
              'local_ref': localRef,
              if (serverCorralUuid != null && serverCorralUuid.isNotEmpty) ...{
                'corral_id': serverCorralUuid,
                'lote_id': serverCorralUuid,
              },
            };
          }
          return m;
        }).toList();
        await cacheService.cacheJson(cacheService.keyCachedAnimals, updated);
      }
    }
  }

  /// Persiste el resultado de [_resolvePendingRefs]; si hay error, deja el
  /// elemento en `error` con el mensaje (sin enviarlo ni borrarlo).
  Future<bool> _prepareItem(
    Map<String, dynamic> rawItem,
    ({Map<String, dynamic> item, String? error}) resolved,
  ) async {
    final itemId = resolved.item['id']?.toString() ?? '';
    if (itemId.isEmpty) return resolved.error == null;
    if (!identical(resolved.item, rawItem)) {
      await cacheService.updateSyncItem(
        itemId,
        payloadOverride: resolved.item['payload'] as Map<String, dynamic>?,
      );
    }
    if (resolved.error != null) {
      await cacheService.updateSyncItem(
        itemId,
        status: 'error',
        errorMessage: resolved.error,
      );
      return false;
    }
    return true;
  }

  Future<bool> _dispatchSingleRawItem(Map<String, dynamic> item) async {
    final itemId = item['id']?.toString() ?? '';
    final retries = (item['retryCount'] as num?)?.toInt() ?? 0;

    try {
      final respData = await remoteDataSource.sendSingleItem(item);
      await _captureCreatedUuids(item, respData);
      final yaRegistrado = respData is Map && respData['reintento'] == true;
      if (itemId.isNotEmpty) {
        await cacheService.updateSyncItem(
          itemId,
          status: 'enviado',
          clearError: !yaRegistrado,
          errorMessage: yaRegistrado ? mensajeYaRegistrado : null,
        );
      }
      return true;
    } on BadRequestException catch (e) {
      // V6: una foto lateral/oblicua encolada antes de la actualización se
      // envía tal cual; el 422 `vista_no_cenital` la deja en error legible.
      final noCenital = e.statusCode == 422 && esFotoNoCenital(item);
      if (itemId.isNotEmpty) {
        await cacheService.updateSyncItem(
          itemId,
          status: noCenital ? 'error' : 'conflicto',
          errorMessage: noCenital ? mensajeVistaNoCenital : e.message,
          retryCount: retries + 1,
        );
      }
      return false;
    } on ForbiddenException catch (e) {
      if (itemId.isNotEmpty) {
        await cacheService.updateSyncItem(
          itemId,
          status: 'conflicto',
          errorMessage: e.message,
          retryCount: retries + 1,
        );
      }
      return false;
    } on NotFoundException catch (e) {
      if (e.codigo == 'pesaje_anulado') {
        if (itemId.isNotEmpty) {
          await cacheService.updateSyncItem(
            itemId,
            status: 'descartado',
            errorMessage: mensajePesajeAnulado,
          );
        }
        return false;
      }
      if (itemId.isNotEmpty) {
        await cacheService.updateSyncItem(
          itemId,
          status: 'conflicto',
          errorMessage: e.message,
          retryCount: retries + 1,
        );
      }
      return false;
    } on AppException catch (e) {
      if (itemId.isNotEmpty) {
        await cacheService.updateSyncItem(
          itemId,
          status: 'error',
          errorMessage: e.message,
          retryCount: retries + 1,
        );
      }
      return false;
    } catch (e) {
      if (itemId.isNotEmpty) {
        await cacheService.updateSyncItem(
          itemId,
          status: 'error',
          errorMessage: e.toString(),
          retryCount: retries + 1,
        );
      }
      return false;
    }
  }

  @override
  Future<Either<Failure, int>> syncOfflineQueue() async {
    final items = cacheService.getOfflineQueue();
    final pendingFifo =
        items.where((item) => !LocalCacheService.estaCerrado(item)).toList();
    if (pendingFifo.isEmpty) return const Right(0);

    int totalProcessed = 0;

    // FIFO: el alta de un animal/corral creado sin conexión va antes que sus
    // pesajes o tratamientos, que se resuelven con el UUID recién capturado.
    for (final rawItem in pendingFifo) {
      final resolved = _resolvePendingRefs(rawItem);
      if (!await _prepareItem(rawItem, resolved)) continue;
      final ok = await _dispatchSingleRawItem(resolved.item);
      if (ok) {
        totalProcessed++;
      }
    }

    if (totalProcessed == 0) {
      return const Left(
        ServerFailure(
          'No se pudieron enviar los registros pendientes. Revise errores o conflictos en la cola.',
        ),
      );
    }
    return Right(totalProcessed);
  }

  @override
  Future<Either<Failure, bool>> retrySingleItem(String id) async {
    final items = cacheService.getOfflineQueue();
    final match = items.cast<Map<String, dynamic>?>().firstWhere(
          (i) => i?['id']?.toString() == id,
          orElse: () => null,
        );
    if (match == null) {
      return const Left(NotFoundFailure('El evento ya no está en la cola local.'));
    }
    if (match['status']?.toString() == 'descartado') {
      return const Left(ValidationFailure(mensajePesajeAnulado));
    }
    final resolved = _resolvePendingRefs(match);
    if (resolved.error != null) {
      await _prepareItem(match, resolved);
      return Left(ServerFailure(resolved.error!));
    }
    await _prepareItem(match, resolved);
    await cacheService.markSyncItemForRetry(id);
    final ok = await _dispatchSingleRawItem(resolved.item);
    if (ok) return const Right(true);

    final updated = cacheService.getOfflineQueue().cast<Map<String, dynamic>?>().firstWhere(
          (i) => i?['id']?.toString() == id,
          orElse: () => null,
        );
    final msg = updated?['errorMessage']?.toString() ?? 'Error al reintentar el envío.';
    return Left(ServerFailure(msg));
  }

  @override
  Future<Either<Failure, void>> removeItem(String id) async {
    try {
      await cacheService.removeSyncItem(id);
      return const Right(null);
    } catch (e) {
      return Left(StorageFailure(e.toString()));
    }
  }

  @override
  Future<Either<Failure, void>> clearSentItems() async {
    try {
      await cacheService.clearSentSyncItems();
      return const Right(null);
    } catch (e) {
      return Left(StorageFailure(e.toString()));
    }
  }

  @override
  Future<Either<Failure, void>> clearQueue() async {
    try {
      await cacheService.clearOfflineQueue();
      return const Right(null);
    } catch (e) {
      return Left(StorageFailure(e.toString()));
    }
  }

  @override
  Future<Either<Failure, DateTime>> downloadOfflineCatalog() async {
    try {
      final data = await remoteDataSource.downloadOfflineCatalog();

      // 1. Retiros activos por animal
      final Map<String, Map<String, dynamic>> withdrawalByAnimal = {};
      if (data['alertasRetiro'] is List) {
        final rawAlerts = (data['alertasRetiro'] as List)
            .whereType<Map<String, dynamic>>()
            .toList();
        await cacheService.cacheJson(cacheService.keyCachedWithdrawals, rawAlerts);
        for (final alert in rawAlerts) {
          final aid = alert['animal_id']?.toString();
          if (aid != null && aid.isNotEmpty) {
            withdrawalByAnimal[aid] = alert;
          }
        }
      }

      // 2. Animales enriquecidos con alertas de retiro para escaneo QR offline (HU06 + HU12)
      if (data['animales'] is List) {
        final models = (data['animales'] as List)
            .whereType<Map<String, dynamic>>()
            .map((raw) {
          final map = Map<String, dynamic>.from(raw);
          final aid = map['id']?.toString();
          if (aid != null && withdrawalByAnimal.containsKey(aid)) {
            final alert = withdrawalByAnimal[aid]!;
            map['estado_sanitario'] = 'Retiro Farmacológico';
            map['medicacion_activa'] = alert['producto_nombre']?.toString();
            map['dias_retiro'] = (alert['dias_restantes'] as num?)?.toInt() ?? 0;
            map['fecha_fin_retiro'] = alert['fecha_fin_retiro']?.toString();
          }
          return PorcinoModel.fromJson(map).toJson();
        }).toList();
        await cacheService.cacheJson(cacheService.keyCachedAnimals, models);
      }

      // 3. Corrales / Lotes
      if (data['corrales'] is List) {
        final lotes = (data['corrales'] as List)
            .whereType<Map<String, dynamic>>()
            .map((raw) => LoteModel.fromJson(raw).toJson())
            .toList();
        await cacheService.cacheJson(cacheService.keyCachedLotes, lotes);
      }

      // 4. Inventario de insumos y medicamentos
      if (data['inventario'] is List) {
        await cacheService.cacheJson(cacheService.keyCachedInventory, data['inventario']);
      }

      // 5. Protocolos de bioseguridad y ejecuciones del día (HU15)
      if (data['protocolos'] is List) {
        final execByProto = <String, Map<String, dynamic>>{};
        if (data['ejecuciones'] is List) {
          for (final ex in (data['ejecuciones'] as List).whereType<Map<String, dynamic>>()) {
            final pid = ex['protocolo_id']?.toString();
            if (pid != null) execByProto[pid] = ex;
          }
        }
        final enrichedProtocols = (data['protocolos'] as List)
            .whereType<Map<String, dynamic>>()
            .map((p) {
          final copy = Map<String, dynamic>.from(p);
          final exec = execByProto[copy['id']?.toString() ?? ''];
          copy['cumplido_hoy'] = exec != null && exec['cumplido'] == true;
          copy['observaciones_hoy'] = exec?['observaciones']?.toString();
          return copy;
        }).toList();
        await cacheService.cacheJson(cacheService.keyCachedProtocols, enrichedProtocols);
      }

      // 6. Servicios reproductivos / partos próximos (HU36)
      if (data['servicios'] is List) {
        await cacheService.cacheJson(cacheService.keyCachedServices, data['servicios']);
      }

      // 7. KPIs + Alertas del Dashboard (HU36)
      if (data['dashboardKpis'] is Map<String, dynamic>) {
        final kpiMap = Map<String, dynamic>.from(data['dashboardKpis'] as Map<String, dynamic>);
        if (data['dashboardAlerts'] is List) {
          kpiMap['alertas'] = data['dashboardAlerts'];
        }
        await cacheService.cacheJson(cacheService.keyCachedDashboard, kpiMap);
      }

      final now = DateTime.now();
      await cacheService.setLastCatalogSyncAt(now);
      return Right(now);
    } on AppException catch (e) {
      return Left(ServerFailure(e.message, e.statusCode));
    } catch (e) {
      return Left(UnexpectedFailure(e.toString()));
    }
  }

  @override
  DateTime? getLastCatalogSyncAt() {
    return cacheService.getLastCatalogSyncAt();
  }

  @override
  Future<Either<Failure, Map<String, dynamic>>> getUserProfile() async {
    try {
      final profile = await remoteDataSource.getUserProfile();
      return Right(profile);
    } on AppException catch (e) {
      // Sin red o sesión inválida: la UI usa el usuario autenticado en caché (authState.user).
      return Left(ServerFailure(e.message, e.statusCode));
    } catch (e) {
      return Left(UnexpectedFailure(e.toString()));
    }
  }
}
