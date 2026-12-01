import 'package:flutter_test/flutter_test.dart';
import 'package:porcitech_mobile/src/core/storage/local_cache_service.dart';
import 'package:porcitech_mobile/src/features/animals/data/datasources/animals_remote_datasource.dart';
import 'package:porcitech_mobile/src/features/animals/data/models/porcino_model.dart';
import 'package:porcitech_mobile/src/features/animals/data/repositories/animals_repository_impl.dart';
import 'package:porcitech_mobile/src/features/feeding/data/datasources/feeding_remote_datasource.dart';
import 'package:porcitech_mobile/src/features/feeding/data/repositories/feeding_repository_impl.dart';
import 'package:porcitech_mobile/src/features/sync/data/datasources/sync_remote_datasource.dart';
import 'package:porcitech_mobile/src/features/sync/data/repositories/sync_repository_impl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/dio_falso.dart';

/// Remoto falso: responde con un UUID del servidor en cada alta y guarda lo
/// que recibe.
class _RemotoFalso implements SyncRemoteDataSource {
  final List<Map<String, dynamic>> enviados = [];
  final Map<String, String> uuidPorEndpoint;

  _RemotoFalso(this.uuidPorEndpoint);

  @override
  Future<dynamic> sendSingleItem(Map<String, dynamic> item) async {
    enviados.add(item);
    final endpoint = item['endpoint']?.toString() ?? '';
    final uuid = uuidPorEndpoint[endpoint];
    return uuid == null ? {'ok': true} : {'id': uuid};
  }

  @override
  Future<Map<String, dynamic>> downloadOfflineCatalog() async => {};

  @override
  Future<Map<String, dynamic>> getUserProfile() async => {};

  @override
  Future<int> sendOfflineQueue(List<Map<String, dynamic>> queueItems) async => 0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const uuidAnimalServidor = '9b2e4c10-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const refAnimalLocal = '11111111-2222-4333-8444-555555555555';

  late SharedPreferences prefs;
  late LocalCacheService cache;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    cache = LocalCacheService(prefs);
  });

  test('el pesaje de un animal creado sin conexión sale con el UUID del servidor',
      () async {
    // Animal creado sin conexión: en caché con su UUID local, sin uuid del servidor.
    await cache.cacheJson(cache.keyCachedAnimals, [
      PorcinoModel(
        id: refAnimalLocal,
        localRef: refAnimalLocal,
        codigo: 'POR-OFF',
        raza: 'Landrace',
        sexo: 'Hembra',
        fechaNacimiento: _fecha,
        loteId: '',
        loteNombre: 'Sin corral asignado',
        pesoActual: 0,
        estadoSanitario: 'Sano',
        fase: 'Levante',
        gdpActualGramoDia: 0,
        diasEnFase: 1,
      ).toJson(),
    ]);
    expect(cache.resolverUuidServidorAnimal(refAnimalLocal), isNull,
        reason: 'mientras no se sincroniza, el animal es pendiente');

    final idAlta = await cache.enqueueSyncItem(
      endpoint: '/animales',
      method: 'POST',
      payload: {'_local_animal_ref': refAnimalLocal, 'codigo_arete': 'POR-OFF'},
      description: 'alta',
    );
    final idPesaje = await cache.enqueueSyncItem(
      endpoint: '/pesajes/manual',
      method: 'POST',
      payload: {'_local_animal_ref': refAnimalLocal, 'peso_kg': 41.0},
      description: 'pesaje',
    );

    final remoto = _RemotoFalso({'/animales': uuidAnimalServidor});
    final repo = SyncRepositoryImpl(remoteDataSource: remoto, cacheService: cache);
    final resultado = await repo.syncOfflineQueue();

    expect(resultado.getOrElse((_) => -1), 2);
    expect(remoto.enviados.map((i) => i['id']), [idAlta, idPesaje]);
    final pesajeEnviado = remoto.enviados[1]['payload'] as Map<String, dynamic>;
    expect(pesajeEnviado['id_cerdo'], uuidAnimalServidor);
    expect(pesajeEnviado.containsKey('_local_animal_ref'), isFalse);
    expect(pesajeEnviado['id_local'], idPesaje, reason: 'id_local intacto');

    // La relación local → servidor queda persistida y la caché actualizada.
    expect(cache.resolverUuidServidorAnimal(refAnimalLocal), uuidAnimalServidor);
    final animal = (cache.getCachedJson(cache.keyCachedAnimals) as List).first as Map;
    expect(animal['id'], uuidAnimalServidor);
    expect(animal['uuid'], uuidAnimalServidor);
    expect(animal['local_ref'], refAnimalLocal);
    expect(
      cache.getOfflineQueue().map((i) => i['status']),
      everyElement('enviado'),
    );
  });

  test('alta offline de corral y ración se envían en orden con UUID real',
      () async {
    const uuidServidor = 'abbb0000-1111-4222-8333-444444444444';
    final adaptador = AdaptadorFalso((peticion) async {
      if (peticion.path == '/corrales') {
        return respuestaJson(201, {'id': uuidServidor});
      }
      expect(peticion.path, '/alimentacion/raciones');
      final body = peticion.data as Map<String, dynamic>;
      expect(body['corral_id'], uuidServidor);
      expect(body['cantidad_kg'], 3.5);
      expect(body.keys.any((key) => key.startsWith('_local_')), isFalse);
      return respuestaJson(201, {'ok': true});
    });
    final cliente = clienteFalso(adaptador);
    final animales = AnimalsRepositoryImpl(
      remoteDataSource: AnimalsRemoteDataSourceImpl(cliente),
      cacheService: cache,
    );
    final alimentacion = FeedingRepositoryImpl(
      remoteDataSource: FeedingRemoteDataSourceImpl(cliente),
      cacheService: cache,
    );

    await cache.setOfflineMode(true);
    final alta = await animales.createLote(
      codigo: 'COR-OFF',
      nombre: 'Creado sin conexión',
      fase: 'Ceba',
      galpon: 'Galpón 1',
    );
    final corral = alta.getOrElse((f) => throw StateError(f.message));
    expect(corral.uuid, isNull);

    // Aún con red disponible, se espera el alta del corral.
    await cache.setOfflineMode(false);
    final racion = await alimentacion.registrarRacion(
      corralId: corral.id,
      corralCodigo: corral.codigo,
      alimentoItemId: 'alimento-1',
      alimentoNombre: 'Alimento de ceba',
      faseAlimentacion: 'ceba',
      cantidadKg: 3.5,
    );
    expect(racion.isRight(), isTrue);
    expect(adaptador.peticiones, isEmpty);
    final cola = cache.getOfflineQueue();
    expect(cola, hasLength(2));
    final payload = cola.last['payload'] as Map;
    expect(payload['_local_corral_ref'], corral.id);
    expect(payload.containsKey('corral_id'), isFalse);

    final sync = SyncRepositoryImpl(
      remoteDataSource: SyncRemoteDataSourceImpl(cliente),
      cacheService: cache,
    );
    expect((await sync.syncOfflineQueue()).getOrElse((_) => -1), 2);
    expect(adaptador.peticiones.map((r) => r.path), [
      '/corrales',
      '/alimentacion/raciones',
    ]);
    expect(cache.resolverUuidServidorCorral(corral.id), uuidServidor);
    final colaFinal = cache.getOfflineQueue();
    expect(colaFinal.map((r) => r['status']), everyElement('enviado'));
    expect(colaFinal.last['payload']['id_local'], payload['id_local']);
  });

  test('una referencia local desconocida no se envía ni se borra: queda en error',
      () async {
    final id = await cache.enqueueSyncItem(
      endpoint: '/pesajes/manual',
      method: 'POST',
      payload: {'_local_animal_ref': refAnimalLocal, 'peso_kg': 12.0},
      description: 'pesaje huérfano',
    );
    final remoto = _RemotoFalso(const {});
    final repo = SyncRepositoryImpl(remoteDataSource: remoto, cacheService: cache);

    final resultado = await repo.syncOfflineQueue();
    expect(resultado.isLeft(), isTrue);
    expect(remoto.enviados, isEmpty);

    final cola = repo.getPendingQueue();
    expect(cola, hasLength(1));
    expect(cola.single.id, id);
    expect(cola.single.status.name, 'error');
    expect(cola.single.errorMessage, contains('todavía no existe en el servidor'));
    expect(cola.single.payload['_local_animal_ref'], refAnimalLocal);
  });

  test('un id que no es local se trata como UUID del servidor fuera del sincronizador',
      () {
    expect(cache.resolverUuidServidorAnimal(uuidAnimalServidor), uuidAnimalServidor);
    expect(
      cache.resolverUuidServidorAnimal(uuidAnimalServidor, asumirServidor: false),
      isNull,
    );
  });
}

final _fecha = DateTime(2026, 6, 1);
