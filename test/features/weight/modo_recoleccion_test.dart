import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:porcitech_mobile/src/core/constants/api_constants.dart';
import 'package:porcitech_mobile/src/core/di/core_providers.dart';
import 'package:porcitech_mobile/src/core/errors/failures.dart';
import 'package:porcitech_mobile/src/core/storage/local_cache_service.dart';
import 'package:porcitech_mobile/src/features/animals/data/models/porcino_model.dart';
import 'package:porcitech_mobile/src/features/animals/domain/entities/porcino_entity.dart';
import 'package:porcitech_mobile/src/features/animals/presentation/controllers/animals_controller.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/data/datasources/weight_remote_datasource.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/data/repositories/weight_repository_impl.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/domain/entities/limites_pesaje.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/domain/entities/weight_record_entity.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/domain/repositories/weight_repository.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/presentation/controllers/weight_controller.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/presentation/screens/registrar_pesaje_porcitech.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/dio_falso.dart';

/// D3 + V11-MOV: modo recolección (Decisión C). Báscula por `/manual`; foto a
/// `/vision` con `persistir=false`, solo de referencia y nunca precargada.
void main() {
  const animal = '0a1b2c3d-2222-4222-8222-222222222222';

  test('el respaldo seguro de LimitesPesaje mantiene movil_pesaje_ia_persistir en false', () {
    expect(LimitesPesaje.respaldo.movilPesajeIaPersistir, isFalse);
    expect(LimitesPesaje.respaldo.modoRecoleccion, isTrue);
  });

  group('foto de referencia (persistir=false)', () {
    late Directory tmp;
    late File foto;
    late LocalCacheService cache;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      cache = LocalCacheService(await SharedPreferences.getInstance());
      tmp = await Directory.systemTemp.createTemp('porcitech_d3_');
      foto = File('${tmp.path}/cerdo.jpg')..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);
    });

    tearDown(() => tmp.delete(recursive: true));

    WeightRepositoryImpl repoCon(AdaptadorFalso adaptador) => WeightRepositoryImpl(
          remoteDataSource: WeightRemoteDataSourceImpl(clienteFalso(adaptador)),
          cacheService: cache,
        );

    Future<Either<Failure, IaWeightEstimationResult>> referencia(
      WeightRepositoryImpl repo,
    ) =>
        repo.estimarPesoPorIa(
          porcinoId: animal,
          animalUuid: animal,
          imagenCenital: foto,
          persistir: LimitesPesaje.respaldo.movilPesajeIaPersistir,
        );

    test('solo va a /vision con persistir=false: nada por /manual', () async {
      final adaptador = AdaptadorFalso((_) async => respuestaJson(200, {
            'peso_estimado_kg': 81.0,
            'metodo_calibracion': 'aruco_en_vivo',
            'persistido': false,
          }));
      final r = await referencia(repoCon(adaptador));
      expect(r.isRight(), isTrue);
      final peticion = adaptador.peticiones.single;
      expect(peticion.path, ApiConstants.iaEstimarPeso);
      expect(camposFormulario(peticion)['persistir'], 'false');
      expect(cache.getOfflineQueue(), isEmpty);
    });

    test('en modo offline no se encola ni se llama al servidor', () async {
      await cache.setOfflineMode(true);
      final adaptador = AdaptadorFalso((_) async => throw StateError('no debe llamarse'));
      final r = await referencia(repoCon(adaptador));
      expect(r.getLeft().toNullable(), isA<NetworkFailure>());
      expect(r.getLeft().toNullable()!.message, WeightRepositoryImpl.mensajeReferenciaSinRed);
      expect(adaptador.peticiones, isEmpty);
      expect(cache.getOfflineQueue(), isEmpty);
    });

    test('sin conexión tampoco se encola', () async {
      final adaptador = AdaptadorFalso(
        (o) async => throw DioException(requestOptions: o, type: DioExceptionType.connectionError),
      );
      final r = await referencia(repoCon(adaptador));
      expect(r.getLeft().toNullable(), isA<NetworkFailure>());
      expect(cache.getOfflineQueue(), isEmpty);
    });

    test('un 5xx devuelve el error en vez de encolar', () async {
      final adaptador = AdaptadorFalso((_) async => respuestaJson(503, {'detail': 'Modelo no cargado'}));
      final r = await referencia(repoCon(adaptador));
      expect(r.getLeft().toNullable()!.message, 'Modelo no cargado');
      expect(cache.getOfflineQueue(), isEmpty);
    });

    test('un animal aún sin sincronizar se estima sin id_cerdo y no se encola', () async {
      // Animal creado sin conexión (D8): solo tiene su referencia local.
      const refLocal = '11111111-2222-4333-8444-555555555555';
      await cache.cacheJson(cache.keyCachedAnimals, [
        PorcinoModel(
          id: refLocal,
          localRef: refLocal,
          codigo: 'POR-OFF',
          raza: 'Landrace',
          sexo: 'Hembra',
          fechaNacimiento: DateTime(2026, 6, 1),
          loteId: '',
          loteNombre: 'Sin corral asignado',
          pesoActual: 0,
          estadoSanitario: 'Sano',
          fase: 'Levante',
          gdpActualGramoDia: 0,
          diasEnFase: 1,
        ).toJson(),
      ]);
      expect(cache.resolverUuidServidorAnimal(refLocal), isNull);
      final adaptador = AdaptadorFalso((_) async => respuestaJson(200, {
            'peso_estimado_kg': 40.0,
            'metodo_calibracion': 'aruco_en_vivo',
          }));
      final r = await repoCon(adaptador).estimarPesoPorIa(
        porcinoId: refLocal,
        imagenCenital: foto,
        persistir: LimitesPesaje.respaldo.movilPesajeIaPersistir,
      );
      expect(r.isRight(), isTrue);
      expect(camposFormulario(adaptador.peticiones.single).containsKey('id_cerdo'), isFalse);
      expect(cache.getOfflineQueue(), isEmpty);
    });
  });

  group('formulario de báscula', () {
    late _RepoEspia repo;
    PorcinoEntity? abiertoPara;
    var guardados = 0;

    final porcino = PorcinoEntity(
      id: animal,
      uuid: animal,
      codigo: 'POR-001',
      corralUuid: '09f46644-0e55-43bf-ad91-3fe894812594',
      raza: 'Landrace',
      sexo: 'Hembra',
      fechaNacimiento: DateTime(2026, 6, 1),
      loteId: '',
      loteNombre: 'Corral 1',
      pesoActual: 60,
      estadoSanitario: 'Sano',
      fase: 'Ceba',
      gdpActualGramoDia: 800,
      diasEnFase: 30,
    );

    final otroPorcino = PorcinoEntity(
      id: 'e25a4e26-67ab-4e99-999d-af0e7fb1b50a',
      uuid: 'e25a4e26-67ab-4e99-999d-af0e7fb1b50a',
      corralUuid: '573632d6-e092-48d4-a594-48361cd3782d',
      codigo: 'POR-002',
      raza: porcino.raza,
      sexo: porcino.sexo,
      fechaNacimiento: porcino.fechaNacimiento,
      loteId: '',
      loteNombre: 'Corral 2',
      pesoActual: 58,
      estadoSanitario: porcino.estadoSanitario,
      fase: porcino.fase,
      gdpActualGramoDia: 800,
      diasEnFase: 30,
    );

    Future<void> abrir(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      repo = _RepoEspia();
      abiertoPara = null;
      guardados = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            weightRepositoryProvider.overrideWithValue(repo),
            animalsNotifierProvider.overrideWith(
              () => _CatalogoPrueba([porcino, otroPorcino]),
            ),
          ],
          child: MaterialApp(
            home: RegistrarPesajePorcitech(
              porcino: porcino,
              onOpenCapturaIa: (p) => abiertoPara = p,
              onPesajeGuardado: () => guardados++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> tocar(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    testWidgets('empieza vacío y guarda por /manual el peso digitado', (tester) async {
      await abrir(tester);
      expect(find.text('Digite en kg el peso que marca la báscula'), findsOneWidget);

      for (final d in ['7', '2', '.', '5']) {
        await tocar(tester, find.text(d).last);
      }
      await tocar(tester, find.text('Confirmar y Guardar Pesaje'));

      expect(repo.pesajes, hasLength(1));
      final p = repo.pesajes.single;
      expect(p.peso, 72.5);
      expect(p.tipo, 'manual');
      expect(p.idLocal, isNotNull);
      expect(repo.fotos, isEmpty);
      expect(guardados, 1);
    });

    for (final accion in ['Reintentar', 'Confirmar y Guardar Pesaje']) {
      testWidgets('$accion reenvía el pesaje original tras cambiar de animal',
          (tester) async {
        await abrir(tester);
        repo.timeoutSiguiente = true;
        for (final d in ['7', '2']) {
          await tocar(tester, find.text(d).last);
        }
        await tocar(tester, find.text('Confirmar y Guardar Pesaje'));
        final original = repo.pesajes.single;
        expect(original.porcinoId, porcino.id);
        expect(original.idLocal, isNotNull);
        expect(guardados, 0);

        await tocar(tester, find.byTooltip('Cambiar Porcino'));
        await tocar(tester, find.text(otroPorcino.codigo));
        expect(find.text('Pesaje • POR-002'), findsOneWidget);
        await tocar(tester, find.text('5').last);

        await tocar(tester, find.text(accion));
        expect(repo.pesajes, [original, original]);
        expect(guardados, 1);
      });
    }

    testWidgets('cancelar el reintento permite confirmar otro registro',
        (tester) async {
      await abrir(tester);
      repo.timeoutSiguiente = true;
      await tocar(tester, find.text('7').last);
      await tocar(tester, find.text('Confirmar y Guardar Pesaje'));
      await tocar(tester, find.text('Cancelar reintento'));
      await tocar(tester, find.byTooltip('Cambiar Porcino'));
      await tocar(tester, find.text(otroPorcino.codigo));
      await tocar(tester, find.text('Confirmar y Guardar Pesaje'));

      expect(repo.pesajes, hasLength(2));
      expect(repo.pesajes.last.porcinoId, otroPorcino.id);
      expect(repo.pesajes.last.idLocal, isNot(repo.pesajes.first.idLocal));
    });

    testWidgets('la foto de referencia abre la cámara sin devolver un peso', (tester) async {
      await abrir(tester);
      await tocar(tester, find.text('Tomar Foto de Referencia (Visión IA)'));
      expect(abiertoPara, porcino);
      expect(repo.pesajes, isEmpty, reason: 'abrir la cámara no registra nada');
    });
  });
}

class _CatalogoPrueba extends AnimalsNotifier {
  _CatalogoPrueba(this.porcinos);

  final List<PorcinoEntity> porcinos;

  @override
  AnimalsListState build() => AnimalsListState(porcinos: porcinos);
}

class _RepoEspia implements WeightRepository {
  bool timeoutSiguiente = false;
  final List<({
    String porcinoId,
    String? animalUuid,
    String? corralUuid,
    double peso,
    DateTime fecha,
    String tipo,
    String? observaciones,
    String? idLocal,
  })> pesajes = [];
  final List<bool> fotos = [];

  @override
  Future<LimitesPesaje> obtenerLimitesPesaje() async => LimitesPesaje.respaldo;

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
    pesajes.add((
      porcinoId: porcinoId,
      animalUuid: animalUuid,
      corralUuid: corralUuid,
      peso: peso,
      fecha: fecha,
      tipo: tipo,
      observaciones: observaciones,
      idLocal: idLocal,
    ));
    if (timeoutSiguiente) {
      timeoutSiguiente = false;
      return Left(RespuestaPendienteFailure('Sin respuesta', idLocal!));
    }
    return Right(WeightRecordEntity(porcinoId: porcinoId, peso: peso, fecha: fecha, tipo: tipo));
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
    fotos.add(persistir);
    return const Left(UnexpectedFailure('no se espera'));
  }
}
