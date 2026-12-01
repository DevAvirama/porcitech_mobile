import 'dart:io';
import 'package:fpdart/fpdart.dart';
import 'package:uuid/uuid.dart';
import 'package:porcitech_mobile/src/core/constants/api_constants.dart';
import 'package:porcitech_mobile/src/core/errors/exceptions.dart';
import 'package:porcitech_mobile/src/core/errors/failures.dart';
import 'package:porcitech_mobile/src/core/storage/local_cache_service.dart';
import 'package:porcitech_mobile/src/core/utils/etiqueta_id.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/data/datasources/weight_remote_datasource.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/domain/entities/limites_pesaje.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/domain/entities/weight_record_entity.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/domain/repositories/weight_repository.dart';
import 'package:porcitech_mobile/src/core/utils/fechas.dart';

class WeightRepositoryImpl implements WeightRepository {
  /// D3: una foto con `persistir=false` solo da una estimación de referencia;
  /// el servidor no guarda nada, así que no tiene sentido encolarla.
  static const String mensajeReferenciaSinRed =
      'Sin conexión: la estimación por foto es solo de referencia y necesita '
      'red. Registre el peso de la báscula: ese sí se guarda sin conexión.';

  final WeightRemoteDataSource remoteDataSource;
  final LocalCacheService cacheService;

  WeightRepositoryImpl({
    required this.remoteDataSource,
    required this.cacheService,
  });

  LimitesPesaje _limitesEnCache() =>
      LimitesPesaje.fromJson(cacheService.getCachedJson(cacheService.keyLimitesPesaje)) ??
      LimitesPesaje.respaldo;

  @override
  Future<LimitesPesaje> obtenerLimitesPesaje() async {
    if (cacheService.isOfflineModeEnabled()) return _limitesEnCache();
    try {
      final limites = await remoteDataSource.getLimitesPesaje();
      await cacheService.cacheJson(cacheService.keyLimitesPesaje, limites.toJson());
      return limites;
    } catch (_) {
      return _limitesEnCache();
    }
  }

  @override
  Future<Either<Failure, WeightRecordEntity>> registrarPesaje({
    required String porcinoId,
    String? animalUuid,
    String? corralUuid,
    required double peso,
    required DateTime fecha,
    required String tipo,
    String? observaciones,
    String? idLocal,
    bool referenciasResueltas = false,
  }) async {
    // D1: un solo `id_local` por pesaje confirmado, igual en línea y en cola.
    final idLocalEvento = idLocal ?? const Uuid().v4();
    final record = WeightRecordEntity(
      porcinoId: porcinoId,
      peso: peso,
      fecha: fecha,
      tipo: tipo,
    );

    // D8: null solo si el animal se creó sin conexión y aún no se sincroniza;
    // entonces el pesaje se encola con la referencia local.
    final resolvedAnimalUuid = referenciasResueltas
        ? animalUuid
        : animalUuid ?? cacheService.resolverUuidServidorAnimal(porcinoId);
    final resolvedCorralUuid = referenciasResueltas
        ? corralUuid
        : corralUuid ?? cacheService.resolverCorralUuidDeAnimal(porcinoId);
    final offlinePayload = <String, dynamic>{
      'id_cerdo': ?resolvedAnimalUuid,
      if (resolvedAnimalUuid == null) '_local_animal_ref': porcinoId,
      'corral_id': ?resolvedCorralUuid,
      'peso_kg': peso,
      'metodo': tipo.toLowerCase().contains('ia') ? 'vision_ai' : 'manual',
      'tiempo': instanteUtc(fecha),
      if (observaciones != null && observaciones.trim().isNotEmpty)
        'observaciones': observaciones.trim(),
      'id_local': idLocalEvento,
    };

    if (cacheService.isOfflineModeEnabled() || resolvedAnimalUuid == null) {
      await cacheService.enqueueSyncItem(
        endpoint: ApiConstants.pesos,
        method: 'POST',
        payload: offlinePayload,
        description: 'Pesaje porcino #${etiquetaCorta(porcinoId)}: $peso kg ($tipo)',
      );
      return Right(record);
    }

    try {
      final remote = await remoteDataSource.registrarPesaje(
        porcinoId: porcinoId,
        animalUuid: resolvedAnimalUuid,
        corralUuid: resolvedCorralUuid,
        peso: peso,
        fecha: fecha,
        tipo: tipo,
        observaciones: observaciones,
        idLocal: idLocalEvento,
      );
      return Right(remote);
    } on ResponseTimeoutException catch (e) {
      // D1: resultado desconocido; no se encola, se reintenta con el mismo id.
      return Left(RespuestaPendienteFailure(e.message, idLocalEvento));
    } on AppException catch (e) {
      if (e.statusCode != null && e.statusCode! >= 400 && e.statusCode! < 500) {
        return Left(ServerFailure(e.message, e.statusCode, e.codigo));
      }
      await cacheService.enqueueSyncItem(
        endpoint: ApiConstants.pesos,
        method: 'POST',
        payload: offlinePayload,
        description: 'Pesaje porcino #${etiquetaCorta(porcinoId)}: $peso kg ($tipo)',
      );
      return Right(record);
    } catch (e) {
      return Left(UnexpectedFailure(e.toString()));
    }
  }

  @override
  Future<Either<Failure, IaWeightEstimationResult>> estimarPesoPorIa({
    required String porcinoId,
    String? animalUuid,
    String? corralUuid,
    required File imagenCenital,
    bool persistir = true,
    DateTime? tiempoCaptura,
    double? tamanoMarcadorCm,
    String? idLocal,
    bool referenciasResueltas = false,
  }) async {
    final idLocalEvento = idLocal ?? const Uuid().v4();
    // Hora de la foto en el dispositivo (D5): se fija aquí y no al sincronizar.
    final capturadaEn = tiempoCaptura ?? DateTime.now();
    final ladoMarcadorCm = tamanoMarcadorCm ?? cacheService.getTamanoMarcadorCm();
    final resolvedAnimalUuid = referenciasResueltas
        ? animalUuid
        : animalUuid ?? cacheService.resolverUuidServidorAnimal(porcinoId);
    final resolvedCorralUuid = referenciasResueltas
        ? corralUuid
        : corralUuid ?? cacheService.resolverCorralUuidDeAnimal(porcinoId);

    Future<IaWeightEstimationResult> queueOfflinePhoto() async {
      final offlinePayload = <String, dynamic>{
        'id_cerdo': ?resolvedAnimalUuid,
        if (resolvedAnimalUuid == null) '_local_animal_ref': porcinoId,
        'corral_id': ?resolvedCorralUuid,
        // D1: se respeta `persistir` del llamador (no se fuerza a true).
        'persistir': persistir.toString(),
        'angulo_vista': ApiConstants.anguloVistaCenital,
        'modo_movil': 'true',
        'marcador_requerido': 'true',
        'tamano_marcador_cm': ladoMarcadorCm.toString(),
        'tiempo_captura': instanteUtc(capturadaEn),
        'id_local': idLocalEvento,
      };
      await cacheService.enqueueSyncItem(
        endpoint: ApiConstants.iaEstimarPeso,
        method: 'POST',
        payload: offlinePayload,
        filePath: imagenCenital.path,
        description: 'Foto cenital de pesaje porcino #${etiquetaCorta(porcinoId)}',
      );
      return IaWeightEstimationResult(
        porcinoId: porcinoId,
        pesoEstimado: 0.0,
        unidad: 'kg',
        metodo: 'cola_offline',
        fecha: DateTime.now(),
        anguloVista: ApiConstants.anguloVistaCenital,
        persistido: false,
      );
    }

    if (!persistir) {
      if (cacheService.isOfflineModeEnabled()) {
        return const Left(NetworkFailure(mensajeReferenciaSinRed));
      }
    } else if (cacheService.isOfflineModeEnabled() || resolvedAnimalUuid == null) {
      final queued = await queueOfflinePhoto();
      return Right(queued);
    }

    try {
      final result = await remoteDataSource.estimarPesoPorIa(
        porcinoId: porcinoId,
        animalUuid: resolvedAnimalUuid,
        corralUuid: resolvedCorralUuid,
        imagenCenital: imagenCenital,
        persistir: persistir,
        tiempoCaptura: capturadaEn,
        tamanoMarcadorCm: ladoMarcadorCm,
        idLocal: idLocalEvento,
      );
      if (result.persistido) {
        await _actualizarAnimalPersistidoEnCache(
          porcinoId: porcinoId,
          animalUuid: resolvedAnimalUuid,
          resultado: result,
        );
      }
      return Right(result);
    } on ResponseTimeoutException catch (e) {
      return Left(RespuestaPendienteFailure(e.message, idLocalEvento));
    } on NoInternetException {
      if (!persistir) return const Left(NetworkFailure(mensajeReferenciaSinRed));
      final queued = await queueOfflinePhoto();
      return Right(queued);
    } on AppException catch (e) {
      if (!persistir ||
          (e.statusCode != null && e.statusCode! >= 400 && e.statusCode! < 500)) {
        return Left(ServerFailure(e.message, e.statusCode, e.codigo));
      }
      final queued = await queueOfflinePhoto();
      return Right(queued);
    } catch (e) {
      return Left(UnexpectedFailure(e.toString()));
    }
  }

  Future<void> _actualizarAnimalPersistidoEnCache({
    required String porcinoId,
    required String? animalUuid,
    required IaWeightEstimationResult resultado,
  }) async {
    final cached = cacheService.getCachedJson(cacheService.keyCachedAnimals);
    if (cached is! List) return;
    final nuevoPesoActual = resultado.pesoActualKg ?? resultado.pesoEstimado;
    bool cambiado = false;
    final actualizados = cached.whereType<Map<String, dynamic>>().map((raw) {
      final id = raw['id']?.toString();
      final uuid = raw['uuid']?.toString();
      final localRef = raw['local_ref']?.toString();
      final coincide = id == porcinoId ||
          localRef == porcinoId ||
          (animalUuid != null && (id == animalUuid || uuid == animalUuid));
      if (!coincide) return raw;
      cambiado = true;
      final curvaActual = (raw['curva_crecimiento'] is List)
          ? List<dynamic>.from(raw['curva_crecimiento'] as List)
          : <dynamic>[];
      if (!resultado.reintento) {
        curvaActual.add({
          'fecha': resultado.fecha.toUtc().toIso8601String(),
          'peso_kg': resultado.pesoEstimado,
          'metodo': 'vision_ai',
        });
      }
      return <String, dynamic>{
        ...raw,
        'peso_actual_kg': nuevoPesoActual,
        'peso_actual': nuevoPesoActual,
        'curva_crecimiento': curvaActual,
      };
    }).toList();
    if (cambiado) {
      await cacheService.cacheJson(cacheService.keyCachedAnimals, actualizados);
    }
  }
}
