import 'dart:io';
import 'package:dio/dio.dart';
import '../../../../core/constants/api_constants.dart';
import '../../../../core/errors/exceptions.dart';
import '../../../../core/network/dio_client.dart';
import '../../domain/entities/limites_pesaje.dart';
import '../../domain/entities/weight_record_entity.dart';
import '../../../../core/utils/fechas.dart';

abstract class WeightRemoteDataSource {
  /// `GET /pesajes/limites` (D7). Lanza [AppException] si falla.
  Future<LimitesPesaje> getLimitesPesaje();

  Future<WeightRecordEntity> registrarPesaje({
    required String porcinoId,
    String? animalUuid,
    String? corralUuid,
    required double peso,
    required DateTime fecha,
    required String tipo,
    String? observaciones,
    String? idLocal,
  });

  Future<IaWeightEstimationResult> estimarPesoPorIa({
    required String porcinoId,
    String? animalUuid,
    String? corralUuid,
    required File imagenCenital,
    bool persistir = true,
    DateTime? tiempoCaptura,
    double tamanoMarcadorCm = 10.0,
    String? idLocal,
  });
}

class WeightRemoteDataSourceImpl implements WeightRemoteDataSource {
  final DioClient _client;

  WeightRemoteDataSourceImpl(this._client);

  @override
  Future<LimitesPesaje> getLimitesPesaje() async {
    try {
      final response = await _client.get(ApiConstants.limitesPesaje);
      final limites = LimitesPesaje.fromJson(response.data);
      if (limites == null) {
        throw const ServerException('Respuesta inválida de /pesajes/limites.');
      }
      return limites;
    } on AppException {
      rethrow;
    } catch (e) {
      throw ServerException(e.toString());
    }
  }

  @override
  Future<WeightRecordEntity> registrarPesaje({
    required String porcinoId,
    String? animalUuid,
    String? corralUuid,
    required double peso,
    required DateTime fecha,
    required String tipo,
    String? observaciones,
    String? idLocal,
  }) async {
    try {
      final payload = <String, dynamic>{
        'id_cerdo': ?animalUuid,
        'corral_id': ?corralUuid,
        'peso_kg': peso,
        'metodo': tipo.toLowerCase().contains('ia') ? 'vision_ai' : 'manual',
        'tiempo': instanteUtc(fecha),
        if (observaciones != null && observaciones.trim().isNotEmpty)
          'observaciones': observaciones.trim(),
        'id_local': ?idLocal,
      };

      final response = await _client.post(
        ApiConstants.pesos,
        data: payload,
      );

      final data = response.data;
      if (data is Map<String, dynamic>) {
        final rawId = data['id_registro'] ?? data['id'];
        return WeightRecordEntity(
          id: rawId?.toString(),
          porcinoId: porcinoId,
          peso: (data['peso_kg'] as num?)?.toDouble() ??
              (data['peso'] as num?)?.toDouble() ??
              peso,
          fecha: fecha,
          tipo: tipo,
          gdpCalculada: (data['gdp'] as num?)?.toDouble(),
        );
      }
      return WeightRecordEntity(porcinoId: porcinoId, peso: peso, fecha: fecha, tipo: tipo);
    } on AppException {
      rethrow;
    } catch (e) {
      throw ServerException(e.toString());
    }
  }

  @override
  Future<IaWeightEstimationResult> estimarPesoPorIa({
    required String porcinoId,
    String? animalUuid,
    String? corralUuid,
    required File imagenCenital,
    bool persistir = true,
    DateTime? tiempoCaptura,
    double tamanoMarcadorCm = 10.0,
    String? idLocal,
  }) async {
    try {
      final fileName = imagenCenital.path.split('/').last;
      final formData = FormData.fromMap({
        'id_cerdo': ?animalUuid,
        'corral_id': ?corralUuid,
        'persistir': persistir.toString(),
        'angulo_vista': ApiConstants.anguloVistaCenital,
        'modo_movil': 'true',
        'marcador_requerido': 'true',
        'tamano_marcador_cm': tamanoMarcadorCm.toString(),
        if (tiempoCaptura != null) 'tiempo_captura': instanteUtc(tiempoCaptura),
        'id_local': ?idLocal,
        'file': await MultipartFile.fromFile(
          imagenCenital.path,
          filename: fileName,
        ),
      });

      final response = await _client.postMultipart(
        ApiConstants.iaEstimarPeso,
        formData: formData,
        timeout: ApiConstants.visionTimeout,
      );

      final data = response.data;
      if (data is Map<String, dynamic>) {
        if (data['detectado'] == false) {
          throw ServerException(
            data['mensaje']?.toString() ??
                'No se detectó ningún ejemplar porcino en la imagen.',
          );
        }
        final persistido = data['persistido'] as bool? ?? false;
        return IaWeightEstimationResult(
          porcinoId: porcinoId,
          pesoEstimado: (data['peso_estimado_kg'] as num?)?.toDouble() ??
              (data['peso_estimado'] as num?)?.toDouble() ??
              0.0,
          unidad: data['unidad'] as String? ?? 'kg',
          metodo: data['metodo'] as String? ??
              (persistido
                  ? 'vision_ai'
                  : (data['fuente'] as String? ?? 'ia_vision')),
          fecha: DateTime.tryParse(data['tiempo_registro']?.toString() ??
                  data['fecha']?.toString() ??
                  '') ??
              DateTime.now(),
          // V9: sin confianza del servidor no se inventa una (la UI muestra "—").
          confianzaIa: (data['confianza'] as num?)?.toDouble(),
          areaCm2: (data['area_cm2'] as num?)?.toDouble(),
          largoCm: (data['largo_cm'] as num?)?.toDouble(),
          anchoCm: (data['ancho_cm'] as num?)?.toDouble(),
          imagenAnotadaBase64: data['imagen_anotada_base64'] as String?,
          anguloVista: data['angulo_vista'] as String?,
          persistido: persistido,
          idRegistroPersistido: _textoONulo(data['id_registro_persistido']),
          pesoActualKg: (data['peso_actual_kg'] as num?)?.toDouble(),
          metodoCalibracion: data['metodo_calibracion']?.toString(),
          advertencia: _textoONulo(data['advertencia']),
          reintento: data['reintento'] as bool? ?? false,
        );
      }
      throw const ServerException('Respuesta inválida del servicio de estimación de peso.');
    } on AppException {
      rethrow;
    } catch (e) {
      throw ServerException(e.toString());
    }
  }

  static String? _textoONulo(dynamic valor) {
    final texto = valor?.toString().trim();
    return texto == null || texto.isEmpty ? null : texto;
  }
}
