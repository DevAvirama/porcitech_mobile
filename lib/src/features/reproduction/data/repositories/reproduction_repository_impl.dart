import 'package:fpdart/fpdart.dart';
import 'package:porcitech_mobile/src/core/constants/api_constants.dart';
import 'package:porcitech_mobile/src/core/errors/exceptions.dart';
import 'package:porcitech_mobile/src/core/errors/failures.dart';
import 'package:porcitech_mobile/src/core/storage/local_cache_service.dart';
import 'package:porcitech_mobile/src/core/utils/etiqueta_id.dart';
import 'package:porcitech_mobile/src/features/reproduction/data/datasources/reproduction_remote_datasource.dart';
import 'package:porcitech_mobile/src/features/reproduction/domain/entities/reproduction_event_entity.dart';
import 'package:porcitech_mobile/src/features/reproduction/domain/repositories/reproduction_repository.dart';
import 'package:porcitech_mobile/src/core/utils/fechas.dart';

class ReproductionRepositoryImpl implements ReproductionRepository {
  final ReproductionRemoteDataSource remoteDataSource;
  final LocalCacheService cacheService;

  ReproductionRepositoryImpl({
    required this.remoteDataSource,
    required this.cacheService,
  });

  @override
  Future<Either<Failure, List<ReproductionServiceEntity>>> getServicios() async {
    if (cacheService.isOfflineModeEnabled()) {
      return const Right([]);
    }
    try {
      final list = await remoteDataSource.getServicios();
      return Right(list);
    } catch (_) {
      return const Right([]);
    }
  }

  @override
  Future<Either<Failure, ReproductionServiceEntity>> registrarServicio({
    required String porcinoId,
    String? hembraUuid,
    required String hembraArete,
    required String tipoServicio,
    String? codigoPajilla,
    required DateTime fechaServicio,
    String? observaciones,
  }) async {
    // D8: null solo si la cerda se creó sin conexión y aún no se sincroniza.
    final resolvedHembraUuid =
        hembraUuid ?? cacheService.resolverUuidServidorAnimal(porcinoId);
    final hembraPendiente = resolvedHembraUuid == null && porcinoId.isNotEmpty;
    final localEntity = ReproductionServiceEntity(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      hembraUuid: resolvedHembraUuid ?? '',
      hembraArete: hembraArete,
      tipoServicio: tipoServicio,
      codigoPajillaMacho: codigoPajilla,
      fechaServicio: fechaServicio,
      fechaProbableParto: fechaServicio.add(const Duration(days: 114)),
      estadoConfirmacion: 'pendiente',
      observaciones: observaciones,
    );

    final offlinePayload = <String, dynamic>{
      'hembra_id': ?resolvedHembraUuid,
      if (hembraPendiente) '_local_animal_ref': porcinoId,
      'tipo_servicio': tipoServicio,
      if (codigoPajilla != null && codigoPajilla.trim().isNotEmpty)
        'codigo_pajilla_macho': codigoPajilla.trim(),
      'fecha_servicio': fechaServicio.toIso8601String().split('T').first,
      'estado_confirmacion': 'pendiente',
      if (observaciones != null && observaciones.trim().isNotEmpty)
        'observaciones': observaciones.trim(),
    };

    if (cacheService.isOfflineModeEnabled() || hembraPendiente) {
      await cacheService.enqueueSyncItem(
        endpoint: ApiConstants.eventosReproductivos,
        method: 'POST',
        payload: offlinePayload,
        description: 'Servicio reproductivo cerda $hembraArete ($tipoServicio)',
      );
      return Right(localEntity);
    }

    try {
      final remote = await remoteDataSource.registrarServicio(
        porcinoId: porcinoId,
        hembraUuid: resolvedHembraUuid,
        hembraArete: hembraArete,
        tipoServicio: tipoServicio,
        codigoPajilla: codigoPajilla,
        fechaServicio: fechaServicio,
        observaciones: observaciones,
      );
      return Right(remote);
    } on AppException catch (e) {
      if (e.statusCode != null && e.statusCode! >= 400 && e.statusCode! < 500) {
        return Left(ServerFailure(e.message, e.statusCode));
      }
      await cacheService.enqueueSyncItem(
        endpoint: ApiConstants.eventosReproductivos,
        method: 'POST',
        payload: offlinePayload,
        description: 'Servicio reproductivo cerda $hembraArete ($tipoServicio)',
      );
      return Right(localEntity);
    } catch (e) {
      return Left(UnexpectedFailure(e.toString()));
    }
  }

  @override
  Future<Either<Failure, bool>> actualizarDiagnosticoServicio({
    required String servicioId,
    required String estadoConfirmacion,
    String? observaciones,
  }) async {
    try {
      final ok = await remoteDataSource.actualizarDiagnosticoServicio(
        servicioId: servicioId,
        estadoConfirmacion: estadoConfirmacion,
        observaciones: observaciones,
      );
      return Right(ok);
    } on AppException catch (e) {
      return Left(ServerFailure(e.message, e.statusCode));
    } catch (e) {
      return Left(UnexpectedFailure(e.toString()));
    }
  }

  @override
  Future<Either<Failure, List<ReproductionEventEntity>>> getPartos() async {
    if (cacheService.isOfflineModeEnabled()) {
      return const Right([]);
    }
    try {
      final list = await remoteDataSource.getPartos();
      return Right(list);
    } catch (_) {
      return const Right([]);
    }
  }

  @override
  Future<Either<Failure, ReproductionEventEntity>> registrarParto({
    required String porcinoId,
    String? hembraUuid,
    String? corralMaternidadUuid,
    required DateTime fecha,
    required int nacidosVivos,
    required int nacidosMuertos,
    required int momias,
    required double pesoTotalCamadaKg,
    int numeroParto = 1,
    String? observaciones,
  }) async {
    // D8: null solo si la cerda se creó sin conexión y aún no se sincroniza.
    final resolvedHembraUuid =
        hembraUuid ?? cacheService.resolverUuidServidorAnimal(porcinoId);
    final hembraPendiente = resolvedHembraUuid == null && porcinoId.isNotEmpty;
    final resolvedCorralUuid =
        corralMaternidadUuid ?? cacheService.resolverCorralUuidDeAnimal(porcinoId);

    final localEntity = ReproductionEventEntity(
      porcinoId: porcinoId,
      hembraUuid: resolvedHembraUuid,
      fecha: fecha,
      nacidosVivos: nacidosVivos,
      nacidosMuertos: nacidosMuertos,
      momias: momias,
      pesoTotalCamadaKg: pesoTotalCamadaKg,
      numeroParto: numeroParto,
      observaciones: observaciones,
    );

    final offlinePayload = <String, dynamic>{
      'hembra_id': ?resolvedHembraUuid,
      if (hembraPendiente) '_local_animal_ref': porcinoId,
      'corral_maternidad_id': ?resolvedCorralUuid,
      'fecha_parto': instanteUtc(fecha),
      'numero_parto': numeroParto,
      'nacidos_vivos': nacidosVivos,
      'nacidos_muertos': nacidosMuertos,
      'momias': momias,
      'peso_camada_total_kg': pesoTotalCamadaKg,
      if (observaciones != null && observaciones.trim().isNotEmpty)
        'observaciones': observaciones.trim(),
    };

    if (cacheService.isOfflineModeEnabled() || hembraPendiente) {
      await cacheService.enqueueSyncItem(
        endpoint: ApiConstants.partos,
        method: 'POST',
        payload: offlinePayload,
        description: 'Parto cerda #${etiquetaCorta(porcinoId)}: $nacidosVivos vivos ($pesoTotalCamadaKg kg)',
      );
      return Right(localEntity);
    }

    try {
      final remote = await remoteDataSource.registrarParto(
        porcinoId: porcinoId,
        hembraUuid: resolvedHembraUuid,
        corralMaternidadUuid: resolvedCorralUuid,
        fecha: fecha,
        nacidosVivos: nacidosVivos,
        nacidosMuertos: nacidosMuertos,
        momias: momias,
        pesoTotalCamadaKg: pesoTotalCamadaKg,
        numeroParto: numeroParto,
        observaciones: observaciones,
      );
      return Right(remote);
    } on AppException catch (e) {
      if (e.statusCode != null && e.statusCode! >= 400 && e.statusCode! < 500) {
        return Left(ServerFailure(e.message, e.statusCode));
      }
      await cacheService.enqueueSyncItem(
        endpoint: ApiConstants.partos,
        method: 'POST',
        payload: offlinePayload,
        description: 'Parto cerda #${etiquetaCorta(porcinoId)}: $nacidosVivos vivos ($pesoTotalCamadaKg kg)',
      );
      return Right(localEntity);
    } catch (e) {
      return Left(UnexpectedFailure(e.toString()));
    }
  }

  @override
  Future<Either<Failure, List<WeaningEventEntity>>> getDestetes() async {
    if (cacheService.isOfflineModeEnabled()) {
      return const Right([]);
    }
    try {
      final list = await remoteDataSource.getDestetes();
      return Right(list);
    } catch (_) {
      return const Right([]);
    }
  }

  @override
  Future<Either<Failure, WeaningEventEntity>> registrarDestete({
    required String porcinoId,
    String? hembraUuid,
    required String hembraArete,
    String? corralDestinoUuid,
    required DateTime fechaDestete,
    required int lechonesDestetados,
    required double pesoTotalKg,
    int diasLactancia = 21,
    String? observaciones,
  }) async {
    // D8: null solo si la cerda se creó sin conexión y aún no se sincroniza.
    final resolvedHembraUuid =
        hembraUuid ?? cacheService.resolverUuidServidorAnimal(porcinoId);
    final hembraPendiente = resolvedHembraUuid == null && porcinoId.isNotEmpty;
    final localEntity = WeaningEventEntity(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      hembraUuid: resolvedHembraUuid ?? '',
      hembraArete: hembraArete,
      fechaDestete: fechaDestete,
      lechonesDestetados: lechonesDestetados,
      pesoTotalKg: pesoTotalKg,
      diasLactancia: diasLactancia,
      observaciones: observaciones,
    );

    final offlinePayload = <String, dynamic>{
      'hembra_id': ?resolvedHembraUuid,
      if (hembraPendiente) '_local_animal_ref': porcinoId,
      'corral_destino_id': ?corralDestinoUuid,
      'fecha_destete': fechaDestete.toIso8601String().split('T').first,
      'lechones_destetados': lechonesDestetados,
      'peso_total_kg': pesoTotalKg,
      'dias_lactancia': diasLactancia,
      if (observaciones != null && observaciones.trim().isNotEmpty)
        'observaciones': observaciones.trim(),
    };

    if (cacheService.isOfflineModeEnabled() || hembraPendiente) {
      await cacheService.enqueueSyncItem(
        endpoint: ApiConstants.destetes,
        method: 'POST',
        payload: offlinePayload,
        description: 'Destete cerda $hembraArete: $lechonesDestetados lechones',
      );
      return Right(localEntity);
    }

    try {
      final remote = await remoteDataSource.registrarDestete(
        porcinoId: porcinoId,
        hembraUuid: resolvedHembraUuid,
        hembraArete: hembraArete,
        corralDestinoUuid: corralDestinoUuid,
        fechaDestete: fechaDestete,
        lechonesDestetados: lechonesDestetados,
        pesoTotalKg: pesoTotalKg,
        diasLactancia: diasLactancia,
        observaciones: observaciones,
      );
      return Right(remote);
    } on AppException catch (e) {
      if (e.statusCode != null && e.statusCode! >= 400 && e.statusCode! < 500) {
        return Left(ServerFailure(e.message, e.statusCode));
      }
      await cacheService.enqueueSyncItem(
        endpoint: ApiConstants.destetes,
        method: 'POST',
        payload: offlinePayload,
        description: 'Destete cerda $hembraArete: $lechonesDestetados lechones',
      );
      return Right(localEntity);
    } catch (e) {
      return Left(UnexpectedFailure(e.toString()));
    }
  }
}
