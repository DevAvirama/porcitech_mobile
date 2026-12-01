import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:porcitech_mobile/src/core/errors/exceptions.dart';
import 'package:porcitech_mobile/src/core/storage/local_cache_service.dart';
import 'package:porcitech_mobile/src/features/sync/data/datasources/sync_remote_datasource.dart';
import 'package:porcitech_mobile/src/features/sync/data/repositories/sync_repository_impl.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/data/datasources/weight_remote_datasource.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/data/repositories/weight_repository_impl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/dio_falso.dart';

class _RemotoSync implements SyncRemoteDataSource {
  final List<Map<String, dynamic>> enviados = [];
  final AppException? error;

  _RemotoSync({this.error});

  @override
  Future<dynamic> sendSingleItem(Map<String, dynamic> item) async {
    enviados.add(item);
    if (error != null) throw error!;
    return {'ok': true};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// V6-MOV: solo vista cenital.
void main() {
  const animal = '0a1b2c3d-2222-4222-8222-222222222222';
  late LocalCacheService cache;
  late Directory tmp;
  late File foto;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    cache = LocalCacheService(await SharedPreferences.getInstance());
    tmp = await Directory.systemTemp.createTemp('porcitech_v6_');
    foto = File('${tmp.path}/cerdo.jpg')..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);
  });

  tearDown(() => tmp.delete(recursive: true));

  test('el envío en línea manda siempre angulo_vista=cenital', () async {
    final adaptador = AdaptadorFalso((_) async => respuestaJson(200, {
          'peso_estimado_kg': 80.0,
          'metodo_calibracion': 'aruco_en_vivo',
          'confianza': 0.8,
          'angulo_vista': 'cenital',
        }));
    final remoto = WeightRemoteDataSourceImpl(clienteFalso(adaptador));
    await remoto.estimarPesoPorIa(
      porcinoId: animal,
      animalUuid: animal,
      imagenCenital: foto,
    );
    expect(camposFormulario(adaptador.peticiones.single)['angulo_vista'], 'cenital');
  });

  test('la foto encolada sin red también va como cenital', () async {
    await cache.setOfflineMode(true);
    final repo = WeightRepositoryImpl(
      remoteDataSource: WeightRemoteDataSourceImpl(
        clienteFalso(AdaptadorFalso((_) async => throw StateError('sin red'))),
      ),
      cacheService: cache,
    );
    await repo.estimarPesoPorIa(porcinoId: animal, animalUuid: animal, imagenCenital: foto);
    final item = cache.getOfflineQueue().single;
    expect((item['payload'] as Map)['angulo_vista'], 'cenital');
    expect(item['description'], contains('cenital'));
  });

  group('fotos laterales u oblicuas encoladas antes de la V6', () {
    Future<Map<String, dynamic>> sincronizar(String vista, AppException error) async {
      await cache.enqueueSyncItem(
        endpoint: '/pesajes/vision',
        method: 'POST',
        payload: {'id_cerdo': animal, 'angulo_vista': vista, 'persistir': 'true'},
        filePath: foto.path,
        description: 'Foto de pesaje ($vista)',
      );
      final remoto = _RemotoSync(error: error);
      final repo = SyncRepositoryImpl(remoteDataSource: remoto, cacheService: cache);
      await repo.syncOfflineQueue();
      expect(remoto.enviados, hasLength(1));
      expect((remoto.enviados.single['payload'] as Map)['angulo_vista'], vista,
          reason: 'se envía tal cual, sin reescribirla como cenital');
      return cache.getOfflineQueue().single;
    }

    test('el 422 deja el elemento en error con el mensaje de repetir la foto', () async {
      final item = await sincronizar(
        'lateral',
        const BadRequestException("La vista 'lateral' no permite estimar el peso", 422),
      );
      expect(item['status'], 'error');
      expect(item['errorMessage'], SyncRepositoryImpl.mensajeVistaNoCenital);
      expect(item['errorMessage'], contains('vista cenital'));
    });

    test('un 422 de otra causa en una foto cenital sigue siendo conflicto', () async {
      final item = await sincronizar(
        'cenital',
        const BadRequestException('No se detectó el cerdo', 422),
      );
      expect(item['status'], 'conflicto');
      expect(item['errorMessage'], 'No se detectó el cerdo');
    });
  });
}
