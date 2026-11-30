import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porcitech_mobile/src/core/constants/api_constants.dart';
import 'package:porcitech_mobile/src/core/errors/exceptions.dart';
import 'package:porcitech_mobile/src/core/errors/failures.dart';
import 'package:porcitech_mobile/src/core/storage/local_cache_service.dart';
import 'package:porcitech_mobile/src/features/sync/data/datasources/sync_remote_datasource.dart';
import 'package:porcitech_mobile/src/features/sync/data/repositories/sync_repository_impl.dart';
import 'package:porcitech_mobile/src/features/sync/domain/entities/sync_item_entity.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/data/datasources/weight_remote_datasource.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/data/repositories/weight_repository_impl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/dio_falso.dart';

/// D1-MOV: tiempo de espera de respuesta ≠ sin conexión, `id_local` estable e
/// idempotencia de la cola offline.
void main() {
  const animal = '0a1b2c3d-2222-4222-8222-222222222222';
  const idLocal = '7f000000-1111-4111-8111-000000000001';
  late Directory tmp;
  late File foto;
  late LocalCacheService cache;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    cache = LocalCacheService(await SharedPreferences.getInstance());
    tmp = await Directory.systemTemp.createTemp('porcitech_d1_');
    foto = File('${tmp.path}/cerdo.jpg')..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);
  });

  tearDown(() => tmp.delete(recursive: true));

  AdaptadorFalso fallaCon(DioExceptionType tipo) => AdaptadorFalso(
        (o) async => throw DioException(requestOptions: o, type: tipo),
      );

  WeightRepositoryImpl repoCon(AdaptadorFalso adaptador) => WeightRepositoryImpl(
        remoteDataSource: WeightRemoteDataSourceImpl(clienteFalso(adaptador)),
        cacheService: cache,
      );

  group('DioClient distingue el tiempo de respuesta de la falta de conexión', () {
    Future<Object?> errorPara(DioExceptionType tipo) async {
      try {
        await clienteFalso(fallaCon(tipo)).get('/pesajes/limites');
      } catch (e) {
        return e;
      }
      return null;
    }

    test('receiveTimeout → ResponseTimeoutException', () async {
      expect(await errorPara(DioExceptionType.receiveTimeout), isA<ResponseTimeoutException>());
    });

    test('sin conexión o envío incompleto → NoInternetException', () async {
      for (final tipo in [
        DioExceptionType.connectionError,
        DioExceptionType.connectionTimeout,
        DioExceptionType.sendTimeout,
      ]) {
        expect(await errorPara(tipo), isA<NoInternetException>(), reason: '$tipo');
      }
    });

    test('/vision usa 60 s de envío y de respuesta', () async {
      final adaptador = AdaptadorFalso((_) async => respuestaJson(200, {
            'peso_estimado_kg': 60.0,
            'metodo_calibracion': 'aruco_en_vivo',
          }));
      await WeightRemoteDataSourceImpl(clienteFalso(adaptador)).estimarPesoPorIa(
        porcinoId: animal,
        animalUuid: animal,
        imagenCenital: foto,
        idLocal: idLocal,
      );
      final peticion = adaptador.peticiones.single;
      expect(peticion.receiveTimeout, ApiConstants.visionTimeout);
      expect(peticion.sendTimeout, ApiConstants.visionTimeout);
      expect(ApiConstants.visionTimeout, const Duration(seconds: 60));
      expect(camposFormulario(peticion)['id_local'], idLocal);
    });
  });

  group('pesaje manual', () {
    Future<void> pesar(WeightRepositoryImpl repo) => repo.registrarPesaje(
          porcinoId: animal,
          animalUuid: animal,
          peso: 70,
          fecha: DateTime.utc(2026, 11, 30, 12),
          tipo: 'manual',
          idLocal: idLocal,
        );

    test('en línea envía el id_local fijado al confirmar', () async {
      final adaptador = AdaptadorFalso((_) async => respuestaJson(201, {
            'id_registro': 'r-1',
            'peso_kg': 70,
            'reintento': false,
          }));
      await pesar(repoCon(adaptador));
      expect((adaptador.peticiones.single.data as Map)['id_local'], idLocal);
    });

    test('sin respuesta a tiempo: no se encola y se devuelve el id para reintentar', () async {
      final r = await repoCon(fallaCon(DioExceptionType.receiveTimeout)).registrarPesaje(
        porcinoId: animal,
        animalUuid: animal,
        peso: 70,
        fecha: DateTime.utc(2026, 11, 30, 12),
        tipo: 'manual',
        idLocal: idLocal,
      );
      final fallo = r.getLeft().toNullable();
      expect(fallo, isA<RespuestaPendienteFailure>());
      expect((fallo! as RespuestaPendienteFailure).idLocal, idLocal);
      expect(cache.getOfflineQueue(), isEmpty);
    });

    test('sin conexión: se encola con el mismo id_local', () async {
      await pesar(repoCon(fallaCon(DioExceptionType.connectionError)));
      final item = cache.getOfflineQueue().single;
      expect((item['payload'] as Map)['id_local'], idLocal);
      expect(item['idLocal'], idLocal);
    });
  });

  group('foto de visión', () {
    test('sin respuesta a tiempo: no se encola', () async {
      final r = await repoCon(fallaCon(DioExceptionType.receiveTimeout)).estimarPesoPorIa(
        porcinoId: animal,
        animalUuid: animal,
        imagenCenital: foto,
        persistir: false,
        idLocal: idLocal,
      );
      expect((r.getLeft().toNullable()! as RespuestaPendienteFailure).idLocal, idLocal);
      expect(cache.getOfflineQueue(), isEmpty);
    });

    test('sin conexión: una foto que se guarda se encola con el mismo id_local', () async {
      await repoCon(fallaCon(DioExceptionType.connectionError)).estimarPesoPorIa(
        porcinoId: animal,
        animalUuid: animal,
        imagenCenital: foto,
        persistir: true,
        idLocal: idLocal,
      );
      final payload = cache.getOfflineQueue().single['payload'] as Map;
      expect(payload['persistir'], 'true');
      expect(payload['id_local'], idLocal);
    });

    test('la cola envía persistir tal como se encoló (no lo fuerza a true)', () async {
      await cache.enqueueSyncItem(
        endpoint: ApiConstants.iaEstimarPeso,
        method: 'POST',
        payload: {'id_cerdo': animal, 'persistir': 'false', 'id_local': idLocal},
        filePath: foto.path,
        description: 'Foto encolada antes de la Ola 4',
      );
      final remoto = _RemotoSync();
      await SyncRepositoryImpl(remoteDataSource: remoto, cacheService: cache)
          .syncOfflineQueue();
      expect((remoto.enviados.single['payload'] as Map)['persistir'], 'false');
    });
  });

  group('cola offline', () {
    Future<String> encolarPesaje() => cache.enqueueSyncItem(
          endpoint: ApiConstants.pesos,
          method: 'POST',
          payload: {'id_cerdo': animal, 'peso_kg': 70, 'id_local': idLocal},
          description: 'Pesaje',
        );

    test('enqueueSyncItem respeta el id_local del payload', () async {
      final id = await encolarPesaje();
      final item = cache.getOfflineQueue().single;
      expect(id, isNot(idLocal), reason: 'la clave de la cola es propia');
      expect(item['idLocal'], idLocal);
      expect((item['payload'] as Map)['id_local'], idLocal);
    });

    test('reintento: true cuenta como enviado ("ya estaba registrado")', () async {
      await encolarPesaje();
      final remoto = _RemotoSync(respuesta: {'id_registro': 'r-1', 'reintento': true});
      final r = await SyncRepositoryImpl(remoteDataSource: remoto, cacheService: cache)
          .syncOfflineQueue();
      expect(r.getOrElse((_) => -1), 1);
      final item = cache.getOfflineQueue().single;
      expect(item['status'], 'enviado');
      expect(item['errorMessage'], SyncRepositoryImpl.mensajeYaRegistrado);
      expect(cache.getPendingSyncCount(), 0);
    });

    test('404 pesaje_anulado: queda descartado, visible y sin reintentos', () async {
      final id = await encolarPesaje();
      final remoto = _RemotoSync(
        error: const NotFoundException('El pesaje fue anulado.', 404, 'pesaje_anulado'),
      );
      final repo = SyncRepositoryImpl(remoteDataSource: remoto, cacheService: cache);
      await repo.syncOfflineQueue();

      final cola = repo.getPendingQueue();
      expect(cola.single.status, SyncItemStatus.descartado);
      expect(cola.single.errorMessage, SyncRepositoryImpl.mensajePesajeAnulado);
      expect(cache.getPendingSyncCount(), 0);

      // Ni la sincronización automática ni el botón lo vuelven a enviar.
      await repo.syncOfflineQueue();
      expect((await repo.retrySingleItem(id)).isLeft(), isTrue);
      expect(remoto.enviados, hasLength(1));
      expect(cache.getOfflineQueue().single['status'], 'descartado');
    });

    test('otro 404 sigue siendo conflicto', () async {
      await encolarPesaje();
      final remoto = _RemotoSync(error: const NotFoundException('Animal no encontrado', 404));
      await SyncRepositoryImpl(remoteDataSource: remoto, cacheService: cache).syncOfflineQueue();
      expect(cache.getOfflineQueue().single['status'], 'conflicto');
    });

    test('un tiempo de espera en la cola deja error y reintenta con el mismo id_local', () async {
      await encolarPesaje();
      final remoto = _RemotoSync(error: const ResponseTimeoutException());
      final repo = SyncRepositoryImpl(remoteDataSource: remoto, cacheService: cache);
      await repo.syncOfflineQueue();
      expect(cache.getOfflineQueue().single['status'], 'error');

      remoto.error = null;
      remoto.respuesta = {'id_registro': 'r-1', 'reintento': true};
      await repo.syncOfflineQueue();
      expect(remoto.enviados.map((i) => (i['payload'] as Map)['id_local']),
          [idLocal, idLocal]);
      expect(cache.getOfflineQueue().single['status'], 'enviado');
    });

    test('el estado descartado se lee desde la caché', () {
      expect(SyncItemStatus.fromString('descartado'), SyncItemStatus.descartado);
    });
  });
}

class _RemotoSync implements SyncRemoteDataSource {
  final List<Map<String, dynamic>> enviados = [];
  AppException? error;
  Object? respuesta;

  _RemotoSync({this.error, this.respuesta});

  @override
  Future<dynamic> sendSingleItem(Map<String, dynamic> item) async {
    enviados.add(item);
    if (error != null) throw error!;
    return respuesta ?? {'ok': true};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
