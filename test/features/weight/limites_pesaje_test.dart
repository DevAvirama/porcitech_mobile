import 'package:flutter_test/flutter_test.dart';
import 'package:porcitech_mobile/src/core/errors/exceptions.dart';
import 'package:porcitech_mobile/src/core/storage/local_cache_service.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/data/datasources/weight_remote_datasource.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/data/repositories/weight_repository_impl.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/domain/entities/limites_pesaje.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RemotoLimites implements WeightRemoteDataSource {
  LimitesPesaje? limites;
  int llamadas = 0;

  @override
  Future<LimitesPesaje> getLimitesPesaje() async {
    llamadas++;
    final l = limites;
    if (l == null) throw const NoInternetException('sin red');
    return l;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('No se esperaba ${invocation.memberName}');
}

/// D7-MOV: límites de `/pesajes/limites` con caché y respaldo 0,5–500 kg.
void main() {
  const servidor = LimitesPesaje(
    pesoMinKg: 1.0,
    pesoMaxKg: 350.0,
    margenFuturoCapturaMin: 10,
    zonaHorariaGranja: 'America/Bogota',
    movilPesajeIaPersistir: true,
  );

  late LocalCacheService cache;
  late _RemotoLimites remoto;
  late WeightRepositoryImpl repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    cache = LocalCacheService(await SharedPreferences.getInstance());
    remoto = _RemotoLimites();
    repo = WeightRepositoryImpl(remoteDataSource: remoto, cacheService: cache);
  });

  group('LimitesPesaje', () {
    test('lee la respuesta del servidor (incluida movil_pesaje_ia_persistir) y rechaza respuestas inválidas', () {
      expect(
        LimitesPesaje.fromJson({
          'peso_min_kg': 1,
          'peso_max_kg': 350,
          'margen_futuro_captura_min': 10,
          'zona_horaria_granja': 'America/Bogota',
          'movil_pesaje_ia_persistir': true,
        }),
        servidor,
      );
      expect(
        LimitesPesaje.fromJson({
          'peso_min_kg': 1,
          'peso_max_kg': 350,
        })?.movilPesajeIaPersistir,
        isFalse,
      );
      expect(LimitesPesaje.fromJson(null), isNull);
      expect(LimitesPesaje.fromJson({'peso_min_kg': 10, 'peso_max_kg': 5}), isNull);
      expect(LimitesPesaje.fromJson({'peso_max_kg': 5}), isNull);
    });

    test('el rango es cerrado como peso_en_rango del backend y respaldo tiene movil_pesaje_ia_persistir=false', () {
      const r = LimitesPesaje.respaldo;
      expect(r.pesoMinKg, 0.5);
      expect(r.pesoMaxKg, 500.0);
      expect(r.movilPesajeIaPersistir, isFalse);
      expect(r.modoRecoleccion, isTrue);
      expect(r.admite(0.5), isTrue);
      expect(r.admite(500.0), isTrue);
      expect(r.admite(0.49), isFalse);
      expect(r.admite(500.1), isFalse);
      expect(r.admite(0), isFalse);
    });
  });

  group('obtenerLimitesPesaje', () {
    test('con red descarga y guarda en caché junto a movil_pesaje_ia_persistir; sin red usa la caché', () async {
      remoto.limites = servidor;
      final descargado = await repo.obtenerLimitesPesaje();
      expect(descargado, servidor);
      expect(descargado.movilPesajeIaPersistir, isTrue);

      final rawCache = cache.getCachedJson(cache.keyLimitesPesaje) as Map<String, dynamic>;
      expect(rawCache['peso_min_kg'], 1.0);
      expect(rawCache['peso_max_kg'], 350.0);
      expect(rawCache['movil_pesaje_ia_persistir'], isTrue);

      remoto.limites = null; // el servidor deja de responder
      final desdeCache = await repo.obtenerLimitesPesaje();
      expect(desdeCache, servidor);
      expect(desdeCache.movilPesajeIaPersistir, isTrue);
      expect(remoto.llamadas, 2);
    });

    test('sin caché ni red devuelve el respaldo 0,5–500 kg', () async {
      final limites = await repo.obtenerLimitesPesaje();
      expect(limites, LimitesPesaje.respaldo);
      expect(limites.esRespaldo, isTrue);
    });

    test('en modo offline no llama al servidor', () async {
      await cache.setOfflineMode(true);
      expect(await repo.obtenerLimitesPesaje(), LimitesPesaje.respaldo);
      expect(remoto.llamadas, 0);
    });
  });

  test('corral_id es opcional: no se envía si la app no lo conoce', () async {
    await cache.setOfflineMode(true);
    const animal = '0a1b2c3d-2222-4222-8222-222222222222';
    await repo.registrarPesaje(
      porcinoId: animal,
      animalUuid: animal,
      peso: 50,
      fecha: DateTime.utc(2026, 11, 30),
      tipo: 'manual',
    );
    final payload = cache.getOfflineQueue().single['payload'] as Map<String, dynamic>;
    expect(payload.containsKey('corral_id'), isFalse);
    expect(payload['id_cerdo'], animal);
  });
}
