import 'dart:io';
import 'package:fpdart/fpdart.dart';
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
  }) async {
    final record = WeightRecordEntity(
      porcinoId: porcinoId,
      peso: peso,
      fecha: fecha,
      tipo: tipo,
    );

    // D8: null solo si el animal se creó sin conexión y aún no se sincroniza;
    // entonces el pesaje se encola con la referencia local.
    final resolvedAnimalUuid =
        animalUuid ?? cacheService.resolverUuidServidorAnimal(porcinoId);
    final resolvedCorralUuid =
        corralUuid ?? cacheService.resolverCorralUuidDeAnimal(porcinoId);
    final offlinePayload = <String, dynamic>{
      'id_cerdo': ?resolvedAnimalUuid,
      if (resolvedAnimalUuid == null) '_local_animal_ref': porcinoId,
      'corral_id': ?resolvedCorralUuid,
      'peso_kg': peso,
      'metodo': tipo.toLowerCase().contains('ia') ? 'vision_ai' : 'manual',
      'tiempo': instanteUtc(fecha),
      if (observaciones != null && observaciones.trim().isNotEmpty)
        'observaciones': observaciones.trim(),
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
      );
      return Right(remote);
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
  }) async {
    // Hora de la foto en el dispositivo (D5): se fija aquí y no al sincronizar.
    final capturadaEn = tiempoCaptura ?? DateTime.now();
    final tamanoMarcadorCm = cacheService.getTamanoMarcadorCm();
    final resolvedAnimalUuid =
        animalUuid ?? cacheService.resolverUuidServidorAnimal(porcinoId);
    final resolvedCorralUuid =
        corralUuid ?? cacheService.resolverCorralUuidDeAnimal(porcinoId);

    Future<IaWeightEstimationResult> queueOfflinePhoto() async {
      final offlinePayload = <String, dynamic>{
        'id_cerdo': ?resolvedAnimalUuid,
        if (resolvedAnimalUuid == null) '_local_animal_ref': porcinoId,
        'corral_id': ?resolvedCorralUuid,
        'persistir': 'true',
        'angulo_vista': ApiConstants.anguloVistaCenital,
        'modo_movil': 'true',
        'marcador_requerido': 'true',
        'tamano_marcador_cm': tamanoMarcadorCm.toString(),
        'tiempo_captura': instanteUtc(capturadaEn),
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

    if (cacheService.isOfflineModeEnabled() || resolvedAnimalUuid == null) {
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
        tamanoMarcadorCm: tamanoMarcadorCm,
      );
      return Right(result);
    } on NoInternetException {
      final queued = await queueOfflinePhoto();
      return Right(queued);
    } on AppException catch (e) {
      if (e.statusCode != null && e.statusCode! >= 400 && e.statusCode! < 500) {
        return Left(ServerFailure(e.message, e.statusCode, e.codigo));
      }
      final queued = await queueOfflinePhoto();
      return Right(queued);
    } catch (e) {
      return Left(UnexpectedFailure(e.toString()));
    }
  }
}
