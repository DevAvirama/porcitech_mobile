import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porcitech_mobile/src/core/constants/api_constants.dart';
import 'package:porcitech_mobile/src/core/di/core_providers.dart';
import 'package:porcitech_mobile/src/core/storage/local_cache_service.dart';
import 'package:porcitech_mobile/src/features/animals/data/models/porcino_model.dart';
import 'package:porcitech_mobile/src/features/animals/domain/entities/porcino_entity.dart';
import 'package:porcitech_mobile/src/features/animals/presentation/controllers/animals_controller.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/data/datasources/weight_remote_datasource.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/data/repositories/weight_repository_impl.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/domain/entities/limites_pesaje.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/presentation/controllers/weight_controller.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/presentation/screens/registrar_pesaje_porcitech.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/dio_falso.dart';

void main() {
  const animalId = '0a1b2c3d-2222-4222-8222-222222222222';
  const corralId = '09f46644-0e55-43bf-ad91-3fe894812594';

  late Directory tmp;
  late File foto;
  late SharedPreferences prefs;
  late LocalCacheService cache;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    cache = LocalCacheService(prefs);
    tmp = await Directory.systemTemp.createTemp('porcitech_flag_ia_');
    foto = File('${tmp.path}/cerdo_aruco.jpg')
      ..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);

    await cache.cacheJson(cache.keyCachedAnimals, [
      PorcinoModel(
        id: animalId,
        uuid: animalId,
        corralUuid: corralId,
        codigo: 'POR-101',
        raza: 'Landrace',
        sexo: 'Hembra',
        fechaNacimiento: DateTime.utc(2026, 6, 1),
        loteId: corralId,
        loteNombre: 'Corral Ceba 1',
        pesoActual: 60.0,
        estadoSanitario: 'Sano',
        fase: 'Ceba',
        gdpActualGramoDia: 800,
        diasEnFase: 30,
      ).toJson(),
    ]);
  });

  tearDown(() => tmp.delete(recursive: true));

  ProviderContainer crearContenedor(AdaptadorFalso adaptador) {
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        localCacheServiceProvider.overrideWithValue(cache),
        weightRemoteDataSourceProvider.overrideWithValue(
          WeightRemoteDataSourceImpl(clienteFalso(adaptador)),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  group('movil_pesaje_ia_persistir == false (respaldo y servidor)', () {
    test(
      'envía persistir=false, no actualiza peso_actual_kg ni encola sin red',
      () async {
        final adaptador = AdaptadorFalso((opciones) async {
          if (opciones.path == ApiConstants.limitesPesaje) {
            return respuestaJson(200, {
              'peso_min_kg': 0.5,
              'peso_max_kg': 500.0,
              'margen_futuro_captura_min': 10,
              'zona_horaria_granja': 'America/Bogota',
              'web_pesaje_foto_habilitado': false,
              'movil_pesaje_ia_persistir': false,
            });
          }
          return respuestaJson(200, {
            'detectado': true,
            'fuente': 'archivo',
            'peso_estimado_kg': 88.4,
            'metodo_calibracion': 'aruco_en_vivo',
            'angulo_vista': 'cenital',
            'persistido': false,
          });
        });

        final container = crearContenedor(adaptador);
        final res =
            await container.read(weightNotifierProvider.notifier).estimarConIa(
                  porcinoId: animalId,
                  animalUuid: animalId,
                  corralUuid: corralId,
                  imageFile: foto,
                );

        expect(res, isNotNull);
        expect(res!.persistido, isFalse);
        expect(res.pesoEstimado, 88.4);

        final visionReq = adaptador.peticiones
            .singleWhere((p) => p.path == ApiConstants.iaEstimarPeso);
        final campos = camposFormulario(visionReq);
        expect(campos['persistir'], 'false');
        expect(campos['marcador_requerido'], 'true');
        expect(campos['tamano_marcador_cm'], '10.0');
        expect(campos['angulo_vista'], 'cenital');
        expect(campos['tiempo_captura'], endsWith('Z'));
        expect(campos['id_local'], isNotEmpty);

        // El peso actual en caché permanece en 60.0 kg (solo vista previa).
        final animalesCache =
            cache.getCachedJson(cache.keyCachedAnimals) as List<dynamic>;
        expect((animalesCache.single as Map)['peso_actual_kg'], 60.0);
        expect(cache.getOfflineQueue(), isEmpty);
      },
    );

    test(
      'si nunca se consultó /limites y no hay red, usa respaldo false y no encola',
      () async {
        final adaptador = AdaptadorFalso(
          (o) async => throw DioException(
            requestOptions: o,
            type: DioExceptionType.connectionError,
          ),
        );

        final container = crearContenedor(adaptador);
        final res =
            await container.read(weightNotifierProvider.notifier).estimarConIa(
                  porcinoId: animalId,
                  animalUuid: animalId,
                  imageFile: foto,
                );

        expect(res, isNull);
        expect(cache.getOfflineQueue(), isEmpty);
        expect(
          container.read(weightNotifierProvider).errorMessage,
          WeightRepositoryImpl.mensajeReferenciaSinRed,
        );
      },
    );
  });

  group('movil_pesaje_ia_persistir == true', () {
    test(
      'en línea envía persistir=true con id_local, marcador, cenital y UTC; actualiza peso_actual_kg e historial vision_ai',
      () async {
        await cache.setTamanoMarcadorCm(12.0);
        final adaptador = AdaptadorFalso((opciones) async {
          if (opciones.path == ApiConstants.limitesPesaje) {
            return respuestaJson(200, {
              'peso_min_kg': 0.5,
              'peso_max_kg': 500.0,
              'margen_futuro_captura_min': 10,
              'zona_horaria_granja': 'America/Bogota',
              'web_pesaje_foto_habilitado': true,
              'movil_pesaje_ia_persistir': true,
            });
          }
          return respuestaJson(200, {
            'detectado': true,
            'fuente': 'archivo',
            'peso_estimado_kg': 124.34,
            'metodo_calibracion': 'aruco_en_vivo',
            'angulo_vista': 'cenital',
            'confianza': 0.95,
            'persistido': true,
            'id_registro_persistido': '99999999-1111-4111-8111-222222222222',
            'tiempo_registro': '2026-11-30T20:00:00Z',
            'peso_actual_kg': 124.34,
          });
        });

        final container = crearContenedor(adaptador);
        final res =
            await container.read(weightNotifierProvider.notifier).estimarConIa(
                  porcinoId: animalId,
                  animalUuid: animalId,
                  corralUuid: corralId,
                  imageFile: foto,
                );

        expect(res, isNotNull);
        expect(res!.persistido, isTrue);
        expect(res.metodo, 'vision_ai');
        expect(res.idRegistroPersistido, '99999999-1111-4111-8111-222222222222');
        expect(res.pesoActualKg, 124.34);

        final visionReq = adaptador.peticiones
            .singleWhere((p) => p.path == ApiConstants.iaEstimarPeso);
        final campos = camposFormulario(visionReq);
        expect(campos['persistir'], 'true');
        expect(campos['marcador_requerido'], 'true');
        expect(campos['tamano_marcador_cm'], '12.0');
        expect(campos['angulo_vista'], 'cenital');
        expect(campos['modo_movil'], 'true');
        expect(campos['tiempo_captura'], endsWith('Z'));
        expect(campos['id_local'], isNotEmpty);

        // La caché de límites y el peso_actual_kg del animal quedan actualizados.
        final limitesCache =
            LimitesPesaje.fromJson(cache.getCachedJson(cache.keyLimitesPesaje));
        expect(limitesCache?.movilPesajeIaPersistir, isTrue);

        final animalCache =
            (cache.getCachedJson(cache.keyCachedAnimals) as List).single as Map;
        expect(animalCache['peso_actual_kg'], 124.34);
        final curva = animalCache['curva_crecimiento'] as List;
        expect((curva.last as Map)['metodo'], 'vision_ai');
        expect((curva.last as Map)['peso_kg'], 124.34);
      },
    );

    test(
      'sin red con movil_pesaje_ia_persistir==true en caché: encola con persistir=true y el mismo id_local',
      () async {
        await cache.cacheJson(
          cache.keyLimitesPesaje,
          const LimitesPesaje(
            pesoMinKg: 0.5,
            pesoMaxKg: 500.0,
            movilPesajeIaPersistir: true,
          ).toJson(),
        );

        const idCapturado = '12345678-1111-4111-8111-abcdefabcdef';
        final adaptador = AdaptadorFalso(
          (o) async => throw DioException(
            requestOptions: o,
            type: DioExceptionType.connectionError,
          ),
        );

        final container = crearContenedor(adaptador);
        final res =
            await container.read(weightNotifierProvider.notifier).estimarConIa(
                  porcinoId: animalId,
                  animalUuid: animalId,
                  corralUuid: corralId,
                  imageFile: foto,
                  idLocal: idCapturado,
                );

        expect(res, isNotNull);
        expect(res!.metodo, 'cola_offline');
        final item = cache.getOfflineQueue().single;
        final payload = item['payload'] as Map<String, dynamic>;
        expect(payload['persistir'], 'true');
        expect(payload['id_local'], idCapturado);
        expect(item['idLocal'], idCapturado);
        expect(payload['marcador_requerido'], 'true');
        expect(payload['angulo_vista'], 'cenital');
        expect(payload['tiempo_captura'], endsWith('Z'));
      },
    );

    test(
      'ante timeout de respuesta congela la operación y reintenta con el mismo id_local sin encolar',
      () async {
        await cache.setTamanoMarcadorCm(12.0);
        var intentoVision = 0;
        final adaptador = AdaptadorFalso((opciones) async {
          if (opciones.path == ApiConstants.limitesPesaje) {
            return respuestaJson(200, {
              'peso_min_kg': 0.5,
              'peso_max_kg': 500.0,
              'movil_pesaje_ia_persistir': intentoVision == 0,
            });
          }
          intentoVision++;
          if (intentoVision == 1) {
            throw DioException(
              requestOptions: opciones,
              type: DioExceptionType.receiveTimeout,
            );
          }
          return respuestaJson(200, {
            'detectado': true,
            'fuente': 'archivo',
            'peso_estimado_kg': 124.34,
            'metodo_calibracion': 'aruco_en_vivo',
            'angulo_vista': 'cenital',
            'persistido': true,
            'reintento': true,
            'id_registro_persistido': '99999999-1111-4111-8111-222222222222',
            'peso_actual_kg': 124.34,
          });
        });

        final container = crearContenedor(adaptador);
        final notifier = container.read(weightNotifierProvider.notifier);

        // Primer intento: timeout de respuesta -> no se encola y queda congelada.
        final primero = await notifier.estimarConIa(
          porcinoId: animalId,
          animalUuid: animalId,
          corralUuid: corralId,
          imageFile: foto,
        );
        expect(primero, isNull);
        expect(cache.getOfflineQueue(), isEmpty);

        final congelada =
            container.read(weightNotifierProvider).operacionIaPendiente;
        expect(congelada, isNotNull);
        expect(congelada!.persistir, isTrue);

        // Aunque cambie el tamaño del marcador antes del reintento, se reenvía
        // exactamente la operación congelada con el mismo id_local y hora UTC.
        await cache.setTamanoMarcadorCm(20.0);
        final reintento = await notifier.reintentarEstimacionIa();
        expect(reintento, isNotNull);
        expect(reintento!.persistido, isTrue);
        expect(reintento.reintento, isTrue);
        expect(
          container.read(weightNotifierProvider).operacionIaPendiente,
          isNull,
        );

        final enviosVision = adaptador.peticiones
            .where((p) => p.path == ApiConstants.iaEstimarPeso)
            .map(camposFormulario)
            .toList();
        expect(enviosVision, hasLength(2));
        expect(enviosVision[1]['id_local'], enviosVision[0]['id_local']);
        expect(
          enviosVision[1]['tiempo_captura'],
          enviosVision[0]['tiempo_captura'],
        );
        expect(enviosVision[1]['persistir'], 'true');
        expect(enviosVision[1]['tamano_marcador_cm'], '12.0');
      },
    );

    testWidgets(
      'con movil_pesaje_ia_persistir==true el formulario manual sigue separado y muestra Pesaje por Cámara Cenital',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await cache.cacheJson(
          cache.keyLimitesPesaje,
          const LimitesPesaje(
            pesoMinKg: 0.5,
            pesoMaxKg: 500.0,
            movilPesajeIaPersistir: true,
          ).toJson(),
        );

        final porcino = PorcinoEntity(
          id: animalId,
          uuid: animalId,
          corralUuid: corralId,
          codigo: 'POR-101',
          raza: 'Landrace',
          sexo: 'Hembra',
          fechaNacimiento: DateTime(2026, 6, 1),
          loteId: corralId,
          loteNombre: 'Corral Ceba 1',
          pesoActual: 60.0,
          estadoSanitario: 'Sano',
          fase: 'Ceba',
          gdpActualGramoDia: 800,
          diasEnFase: 30,
        );

        final adaptador = AdaptadorFalso((opciones) async {
          if (opciones.path == ApiConstants.limitesPesaje) {
            return respuestaJson(200, {
              'peso_min_kg': 0.5,
              'peso_max_kg': 500.0,
              'movil_pesaje_ia_persistir': true,
            });
          }
          throw StateError('No se esperaba otra petición');
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              localCacheServiceProvider.overrideWithValue(cache),
              weightRemoteDataSourceProvider.overrideWithValue(
                WeightRemoteDataSourceImpl(clienteFalso(adaptador)),
              ),
              animalsNotifierProvider.overrideWith(
                () => _CatalogoFijo([porcino]),
              ),
            ],
            child: MaterialApp(
              home: RegistrarPesajePorcitech(
                porcino: porcino,
                onOpenCapturaIa: (_) {},
                onPesajeGuardado: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Pesaje por Cámara Cenital (Visión IA)'),
          findsOneWidget,
        );
        expect(
          find.text('Digite en kg el peso que marca la báscula'),
          findsOneWidget,
        );
      },
    );
  });
}

class _CatalogoFijo extends AnimalsNotifier {
  _CatalogoFijo(this.lista);
  final List<PorcinoEntity> lista;

  @override
  AnimalsListState build() => AnimalsListState(porcinos: lista);
}
