import 'dart:io';
import 'package:fpdart/fpdart.dart';
import '../../../../core/errors/failures.dart';
import '../entities/limites_pesaje.dart';
import '../entities/weight_record_entity.dart';

abstract class WeightRepository {
  /// Límites de peso del servidor; sin red usa la última copia en caché y, si
  /// no hay ninguna, [LimitesPesaje.respaldo]. Nunca falla.
  Future<LimitesPesaje> obtenerLimitesPesaje();

  /// `corralUuid` es opcional (D7-BE): el servidor usa el corral del animal;
  /// solo se envía cuando la app lo conoce.
  /// Con [referenciasResueltas], se conservan los valores de la operación
  /// original, incluso si se omitió el corral.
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
  });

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
  });
}
