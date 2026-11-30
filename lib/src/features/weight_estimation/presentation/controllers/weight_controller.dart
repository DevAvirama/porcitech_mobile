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

final weightRemoteDataSourceProvider = Provider<WeightRemoteDataSource>((ref) {
  final dioClient = ref.watch(dioClientProvider);
  return WeightRemoteDataSourceImpl(dioClient);
});

final weightRepositoryProvider = Provider<WeightRepository>((ref) {
  final remote = ref.watch(weightRemoteDataSourceProvider);
  final cache = ref.watch(localCacheServiceProvider);
  return WeightRepositoryImpl(remoteDataSource: remote, cacheService: cache);
});

/// Límites de peso del servidor (D7); con respaldo 0,5–500 kg sin red.
final limitesPesajeProvider = FutureProvider<LimitesPesaje>((ref) {
  return ref.watch(weightRepositoryProvider).obtenerLimitesPesaje();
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

  const WeightState({
    this.isLoading = false,
    this.lastRecord,
    this.iaResult,
    this.errorMessage,
    this.isSuccess = false,
    this.idLocalPendiente,
  });

  WeightState copyWith({
    bool? isLoading,
    WeightRecordEntity? lastRecord,
    IaWeightEstimationResult? iaResult,
    String? errorMessage,
    bool? isSuccess,
    String? idLocalPendiente,
  }) {
    return WeightState(
      isLoading: isLoading ?? this.isLoading,
      lastRecord: lastRecord ?? this.lastRecord,
      iaResult: iaResult ?? this.iaResult,
      errorMessage: errorMessage,
      isSuccess: isSuccess ?? this.isSuccess,
      idLocalPendiente: idLocalPendiente,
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
        );
        return false;
      },
      (record) {
        state = state.copyWith(isLoading: false, lastRecord: record, isSuccess: true);
        return true;
      },
    );
  }

  Future<IaWeightEstimationResult?> estimarConIa({
    required String porcinoId,
    String? animalUuid,
    String? corralUuid,
    required File imageFile,
    bool persistir = true,
    DateTime? tiempoCaptura,
    String? idLocal,
  }) async {
    state = state.copyWith(isLoading: true, errorMessage: null);
    final result = await _repository.estimarPesoPorIa(
      porcinoId: porcinoId,
      animalUuid: animalUuid,
      corralUuid: corralUuid,
      imagenCenital: imageFile,
      persistir: persistir,
      tiempoCaptura: tiempoCaptura,
      idLocal: idLocal,
    );

    return result.fold(
      (failure) {
        state = state.copyWith(
          isLoading: false,
          errorMessage: mensajeParaFallo(failure),
          idLocalPendiente:
              failure is RespuestaPendienteFailure ? failure.idLocal : null,
        );
        return null;
      },
      (res) {
        state = state.copyWith(isLoading: false, iaResult: res);
        return res;
      },
    );
  }

  void resetState() {
    state = const WeightState();
  }
}

final weightNotifierProvider =
    NotifierProvider<WeightNotifier, WeightState>(WeightNotifier.new);
