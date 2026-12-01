import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:porcitech_mobile/src/core/di/core_providers.dart';
import 'package:porcitech_mobile/src/core/errors/failures.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/data/datasources/weight_remote_datasource.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/data/repositories/weight_repository_impl.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/domain/entities/limites_pesaje.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/domain/entities/weight_record_entity.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/domain/repositories/weight_repository.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/presentation/utils/vision_textos.dart';
import 'package:uuid/uuid.dart';

final weightRemoteDataSourceProvider = Provider<WeightRemoteDataSource>((ref) {
  final dioClient = ref.watch(dioClientProvider);
  return WeightRemoteDataSourceImpl(dioClient);
});

final weightRepositoryProvider = Provider<WeightRepository>((ref) {
  final remote = ref.watch(weightRemoteDataSourceProvider);
  final cache = ref.watch(localCacheServiceProvider);
  return WeightRepositoryImpl(remoteDataSource: remote, cacheService: cache);
});

/// Límites de peso y flags de IA del servidor (D7 / V11); con respaldo en caché o local.
final limitesPesajeProvider = FutureProvider<LimitesPesaje>((ref) {
  return ref.watch(weightRepositoryProvider).obtenerLimitesPesaje();
});

/// Límites efectivos inmediatos: usa la respuesta de [limitesPesajeProvider] y,
/// mientras carga, la última copia en caché o [LimitesPesaje.respaldo].
final limitesPesajeEfectivosProvider = Provider<LimitesPesaje>((ref) {
  final asyncLimites = ref.watch(limitesPesajeProvider);
  if (asyncLimites.asData != null) {
    return asyncLimites.asData!.value;
  }
  final cache = ref.watch(localCacheServiceProvider);
  return LimitesPesaje.fromJson(cache.getCachedJson(cache.keyLimitesPesaje)) ??
      LimitesPesaje.respaldo;
});

/// Operación de pesaje por visión congelada al momento de la captura para
/// reintentar de forma idempotente tras un timeout de respuesta (D1).
typedef OperacionIaCongelada = ({
  String porcinoId,
  String? animalUuid,
  String? corralUuid,
  File imageFile,
  bool persistir,
  DateTime tiempoCaptura,
  double tamanoMarcadorCm,
  String idLocal,
});

class WeightState {
  final bool isLoading;
  final WeightRecordEntity? lastRecord;
  final IaWeightEstimationResult? iaResult;
  final String? errorMessage;
  final bool isSuccess;

  /// D1: `id_local` del último envío sin respuesta a tiempo; la UI ofrece
  /// "Reintentar" con este mismo valor. Se limpia en cada operación.
  final String? idLocalPendiente;

  /// Operación de foto IA congelada cuando se agota el tiempo de respuesta.
  final OperacionIaCongelada? operacionIaPendiente;

  const WeightState({
    this.isLoading = false,
    this.lastRecord,
    this.iaResult,
    this.errorMessage,
    this.isSuccess = false,
    this.idLocalPendiente,
    this.operacionIaPendiente,
  });

  WeightState copyWith({
    bool? isLoading,
    WeightRecordEntity? lastRecord,
    IaWeightEstimationResult? iaResult,
    String? errorMessage,
    bool? isSuccess,
    String? idLocalPendiente,
    OperacionIaCongelada? operacionIaPendiente,
  }) {
    return WeightState(
      isLoading: isLoading ?? this.isLoading,
      lastRecord: lastRecord ?? this.lastRecord,
      iaResult: iaResult ?? this.iaResult,
      errorMessage: errorMessage,
      isSuccess: isSuccess ?? this.isSuccess,
      idLocalPendiente: idLocalPendiente,
      operacionIaPendiente: operacionIaPendiente,
    );
  }
}

class WeightNotifier extends Notifier<WeightState> {
  @override
  WeightState build() => const WeightState();

  WeightRepository get _repository => ref.read(weightRepositoryProvider);

  Future<bool> registrarPesaje({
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
    state = state.copyWith(isLoading: true, errorMessage: null, isSuccess: false);
    final result = await _repository.registrarPesaje(
      porcinoId: porcinoId,
      animalUuid: animalUuid,
      corralUuid: corralUuid,
      peso: peso,
      fecha: fecha,
      tipo: tipo,
      observaciones: observaciones,
      idLocal: idLocal,
      referenciasResueltas: referenciasResueltas,
    );

    return result.fold(
      (failure) {
        state = state.copyWith(
          isLoading: false,
          errorMessage: mensajeParaFallo(failure),
          idLocalPendiente:
              failure is RespuestaPendienteFailure ? failure.idLocal : null,
          operacionIaPendiente: state.operacionIaPendiente,
        );
        return false;
      },
      (record) {
        state = state.copyWith(
          isLoading: false,
          lastRecord: record,
          isSuccess: true,
          operacionIaPendiente: state.operacionIaPendiente,
        );
        return true;
      },
    );
  }

  /// Ejecuta el flujo de pesaje por visión (`/api/v1/pesajes/vision`).
  /// Si [persistir] no se especifica, lee `movil_pesaje_ia_persistir` desde
  /// `/pesajes/limites` (o su caché, respaldo `false`).
  Future<IaWeightEstimationResult?> estimarConIa({
    required String porcinoId,
    String? animalUuid,
    String? corralUuid,
    required File imageFile,
    bool? persistir,
    DateTime? tiempoCaptura,
    double? tamanoMarcadorCm,
    String? idLocal,
    bool referenciasResueltas = false,
  }) async {
    state = state.copyWith(isLoading: true, errorMessage: null, isSuccess: false);

    final efectivoPersistir =
        persistir ?? (await _repository.obtenerLimitesPesaje()).movilPesajeIaPersistir;
    final cache = ref.read(localCacheServiceProvider);
    final resolvedAnimalUuid = referenciasResueltas
        ? animalUuid
        : animalUuid ?? cache.resolverUuidServidorAnimal(porcinoId);
    final resolvedCorralUuid = referenciasResueltas
        ? corralUuid
        : corralUuid ?? cache.resolverCorralUuidDeAnimal(porcinoId);
    final capturadaEnUtc = (tiempoCaptura ?? DateTime.now()).toUtc();
    final ladoMarcador = tamanoMarcadorCm ?? cache.getTamanoMarcadorCm();
    final idLocalEstable = idLocal ?? const Uuid().v4();

    final operacionCongelada = (
      porcinoId: porcinoId,
      animalUuid: resolvedAnimalUuid,
      corralUuid: resolvedCorralUuid,
      imageFile: imageFile,
      persistir: efectivoPersistir,
      tiempoCaptura: capturadaEnUtc,
      tamanoMarcadorCm: ladoMarcador,
      idLocal: idLocalEstable,
    );

    final result = await _repository.estimarPesoPorIa(
      porcinoId: porcinoId,
      animalUuid: resolvedAnimalUuid,
      corralUuid: resolvedCorralUuid,
      imagenCenital: imageFile,
      persistir: efectivoPersistir,
      tiempoCaptura: capturadaEnUtc,
      tamanoMarcadorCm: ladoMarcador,
      idLocal: idLocalEstable,
      referenciasResueltas: true,
    );

    return result.fold(
      (failure) {
        final esTimeout = failure is RespuestaPendienteFailure;
        state = state.copyWith(
          isLoading: false,
          errorMessage: mensajeParaFallo(failure),
          idLocalPendiente: esTimeout ? failure.idLocal : null,
          operacionIaPendiente: esTimeout ? operacionCongelada : null,
        );
        return null;
      },
      (res) {
        state = state.copyWith(
          isLoading: false,
          iaResult: res,
          isSuccess: res.persistido || res.metodo == 'cola_offline',
          idLocalPendiente: null,
          operacionIaPendiente: null,
        );
        return res;
      },
    );
  }

  /// Reintenta la operación de foto IA congelada tras un timeout de respuesta,
  /// conservando exactamente el mismo `id_local`, hora UTC y parámetros.
  Future<IaWeightEstimationResult?> reintentarEstimacionIa() async {
    final pendiente = state.operacionIaPendiente;
    if (pendiente == null) return null;
    return estimarConIa(
      porcinoId: pendiente.porcinoId,
      animalUuid: pendiente.animalUuid,
      corralUuid: pendiente.corralUuid,
      imageFile: pendiente.imageFile,
      persistir: pendiente.persistir,
      tiempoCaptura: pendiente.tiempoCaptura,
      tamanoMarcadorCm: pendiente.tamanoMarcadorCm,
      idLocal: pendiente.idLocal,
      referenciasResueltas: true,
    );
  }

  void cancelarReintentoIa() {
    state = state.copyWith(
      errorMessage: null,
      idLocalPendiente: null,
      operacionIaPendiente: null,
    );
  }

  void resetState() {
    state = const WeightState();
  }
}

final weightNotifierProvider =
    NotifierProvider<WeightNotifier, WeightState>(WeightNotifier.new);
