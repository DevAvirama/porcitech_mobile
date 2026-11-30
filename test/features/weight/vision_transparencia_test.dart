import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:porcitech_mobile/src/core/errors/exceptions.dart';
import 'package:porcitech_mobile/src/core/errors/failures.dart';
import 'package:porcitech_mobile/src/core/storage/local_cache_service.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/data/datasources/weight_remote_datasource.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/data/repositories/weight_repository_impl.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/presentation/utils/vision_textos.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/dio_falso.dart';

/// V9-MOV: transparencia de la respuesta de visión, marcador obligatorio y
/// `codigo` de los errores del backend.
void main() {
  const animal = '0a1b2c3d-2222-4222-8222-222222222222';
  late Directory tmp;
  late File foto;
  late LocalCacheService cache;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    cache = LocalCacheService(await SharedPreferences.getInstance());
    tmp = await Directory.systemTemp.createTemp('porcitech_v9_');
    foto = File('${tmp.path}/cerdo.jpg')..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);
  });

  tearDown(() => tmp.delete(recursive: true));

  WeightRepositoryImpl repoCon(AdaptadorFalso adaptador) => WeightRepositoryImpl(
        remoteDataSource: WeightRemoteDataSourceImpl(clienteFalso(adaptador)),
        cacheService: cache,
      );

  group('respuesta de visión', () {
    test('sin confianza no se inventa un valor; se leen calibración y advertencia', () async {
      final adaptador = AdaptadorFalso((_) async => respuestaJson(200, {
            'peso_estimado_kg': 72.4,
            'metodo_calibracion': 'fabrica_cenital',
            'advertencia': 'Escala de fábrica: el peso es orientativo.',
            'angulo_vista': 'cenital',
          }));
      final r = (await repoCon(adaptador).estimarPesoPorIa(
        porcinoId: animal,
        animalUuid: animal,
        imagenCenital: foto,
      ))
          .getOrElse((f) => throw StateError(f.message));
      expect(r.confianzaIa, isNull);
      expect(textoConfianza(r.confianzaIa), '—');
      expect(r.metodoCalibracion, 'fabrica_cenital');
      expect(etiquetaMetodoCalibracion(r.metodoCalibracion), 'Escala de fábrica (sin calibrar)');
      expect(r.advertencia, 'Escala de fábrica: el peso es orientativo.');
    });

    test('la confianza del servidor se muestra tal cual', () {
      expect(textoConfianza(0.613), '61%');
      expect(etiquetaMetodoCalibracion(null), 'Calibración no informada');
      expect(etiquetaMetodoCalibracion('otro_metodo'), 'otro_metodo');
    });
  });

  group('marcador obligatorio', () {
    test('cada foto envía marcador_requerido=true y el tamaño configurado', () async {
      await cache.setTamanoMarcadorCm(15.5);
      final adaptador = AdaptadorFalso((_) async => respuestaJson(200, {
            'peso_estimado_kg': 50.0,
            'metodo_calibracion': 'aruco_en_vivo',
          }));
      await repoCon(adaptador).estimarPesoPorIa(
        porcinoId: animal,
        animalUuid: animal,
        imagenCenital: foto,
      );
      final campos = camposFormulario(adaptador.peticiones.single);
      expect(campos['marcador_requerido'], 'true');
      expect(campos['tamano_marcador_cm'], '15.5');
    });

    test('la foto encolada también lleva el marcador', () async {
      await cache.setOfflineMode(true);
      await repoCon(AdaptadorFalso((_) async => throw StateError('sin red')))
          .estimarPesoPorIa(porcinoId: animal, animalUuid: animal, imagenCenital: foto);
      final payload = cache.getOfflineQueue().single['payload'] as Map;
      expect(payload['marcador_requerido'], 'true');
      expect(payload['tamano_marcador_cm'], '10.0');
    });

    test('el ajuste local vale 10 cm por defecto y solo acepta (1, 100]', () async {
      expect(cache.getTamanoMarcadorCm(), 10.0);
      for (final invalido in [1.0, 0.5, 0.0, -3.0, 100.01, double.nan, double.infinity]) {
        expect(() => cache.setTamanoMarcadorCm(invalido), throwsArgumentError,
            reason: '$invalido');
      }
      await cache.setTamanoMarcadorCm(100);
      expect(cache.getTamanoMarcadorCm(), 100.0);
      await cache.setTamanoMarcadorCm(1.01);
      expect(cache.getTamanoMarcadorCm(), 1.01);
    });
  });

  group('errores con codigo', () {
    test('DioClient lee detail y codigo del cuerpo de error', () async {
      final adaptador = AdaptadorFalso((_) async => respuestaJson(422, {
            'detail': 'No se detectó el marcador ArUco en la imagen.',
            'codigo': 'marcador_no_detectado',
            'motivo_rechazo': 'marcador_no_detectado',
          }));
      final remoto = WeightRemoteDataSourceImpl(clienteFalso(adaptador));
      await expectLater(
        remoto.estimarPesoPorIa(porcinoId: animal, animalUuid: animal, imagenCenital: foto),
        throwsA(isA<BadRequestException>()
            .having((e) => e.statusCode, 'statusCode', 422)
            .having((e) => e.codigo, 'codigo', 'marcador_no_detectado')
            .having((e) => e.message, 'message', 'No se detectó el marcador ArUco en la imagen.')),
      );
    });

    test('el 422 llega al dominio con su codigo y no se encola', () async {
      final adaptador = AdaptadorFalso((_) async => respuestaJson(422, {
            'detail': "La vista 'lateral' no permite estimar el peso",
            'codigo': 'vista_no_cenital',
          }));
      final r = await repoCon(adaptador).estimarPesoPorIa(
        porcinoId: animal,
        animalUuid: animal,
        imagenCenital: foto,
      );
      final fallo = r.getLeft().toNullable()!;
      expect(fallo.codigo, 'vista_no_cenital');
      expect(fallo.statusCode, 422);
      expect(cache.getOfflineQueue(), isEmpty);
    });

    test('mensajeParaFallo une la guía del codigo y el detail legible', () {
      expect(
        mensajeParaFallo(const ServerFailure('Peso 900 kg fuera de 0.5–500 kg', 422, 'peso_fuera_de_rango')),
        'El peso está fuera del rango aceptado por el servidor.\nPeso 900 kg fuera de 0.5–500 kg',
      );
      expect(mensajeParaFallo(const ServerFailure('Detalle sin código', 422)), 'Detalle sin código');
      expect(
        mensajeParaFallo(const ServerFailure('', 422, 'vista_no_cenital')),
        'Solo se acepta la vista cenital: toma la foto desde arriba del lomo.',
      );
    });
  });
}
