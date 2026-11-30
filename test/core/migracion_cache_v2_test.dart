import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:porcitech_mobile/src/core/storage/local_cache_service.dart';
import 'package:porcitech_mobile/src/core/storage/migracion_cache_v2.dart';
import 'package:porcitech_mobile/src/features/animals/data/models/lote_model.dart';
import 'package:porcitech_mobile/src/features/animals/data/models/porcino_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// D8 (M-09): migración v1 (ids `int`) → v2 (UUID en texto) de caché y cola.
void main() {
  const colaKey = LocalCacheService.claveColaOffline;
  const lotesKey = LocalCacheService.claveLotes;
  const animalesKey = LocalCacheService.claveAnimales;

  // UUID del servidor y su entero v1 (8 primeros hex, como hacía parseNumericId).
  const corralServidor = '5e1f0a2b-1111-4111-8111-111111111111';
  const animalServidor = '0a1b2c3d-2222-4222-8222-222222222222';
  const animalSincronizado = '7f00aa11-3333-4333-8333-333333333333';
  final hashCorralServidor = int.parse('5e1f0a2b', radix: 16);
  final hashAnimalServidor = int.parse('0a1b2c3d', radix: 16);

  // Enteros v1 de registros creados sin conexión (epoch en segundos).
  const loteOffline = 1732900000;
  const animalOffline = 1732900100;
  const animalOfflineSincronizado = 1732900200;

  /// Generador determinista de UUID v4 locales.
  String Function() generador([String prefijo = 'a']) {
    var n = 0;
    return () {
      n++;
      return '${prefijo * 8}-0000-4000-8000-${n.toString().padLeft(12, '0')}';
    };
  }

  Map<String, Object?> estado(SharedPreferences prefs) => {
        for (final k in (prefs.getKeys().toList()..sort())) k: prefs.get(k),
      };

  List<Map<String, dynamic>> leer(SharedPreferences prefs, String key) =>
      (jsonDecode(prefs.getString(key)!) as List)
          .cast<Map<String, dynamic>>();

  Map<String, dynamic> item(
    String id,
    String endpoint,
    Map<String, dynamic> payload, {
    String status = 'pendiente',
  }) =>
      {
        'id': id,
        'idLocal': id,
        'endpoint': endpoint,
        'method': 'POST',
        'payload': {...payload, 'id_local': id},
        'description': 'item $id',
        'status': status,
        'errorMessage': null,
        'retryCount': 0,
        'createdAt': '2026-11-20T10:00:00.000',
      };

  /// Caché y cola tal como las dejaba la app v1.
  Map<String, Object> estadoV1({List<Map<String, dynamic>>? colaExtra}) {
    final lotes = [
      {
        'id': corralServidor,
        'uuid': corralServidor,
        'codigo': 'COR-01',
        'nombre': 'Ceba 1',
        'fase': 'ceba',
      },
      {
        'id': loteOffline,
        'uuid': null,
        'codigo': 'COR-OFF',
        'nombre': 'Creado sin red',
        'fase': 'ceba',
      },
    ];
    final animales = [
      {
        'id': animalServidor,
        'uuid': animalServidor,
        'corral_id': corralServidor,
        'lote': hashCorralServidor,
        'codigo_arete': 'POR-1',
      },
      {
        'id': animalOffline,
        'uuid': null,
        'corral_id': null,
        'lote': loteOffline,
        'codigo_arete': 'POR-OFF',
      },
      {
        // Creado sin red y ya sincronizado: v1 conservaba el int en `id`.
        'id': animalOfflineSincronizado,
        'uuid': animalSincronizado,
        'corral_id': corralServidor,
        'lote': hashCorralServidor,
        'codigo_arete': 'POR-SYNC',
      },
    ];
    final cola = [
      item('q1', '/corrales', {'_local_corral_id': loteOffline, 'codigo': 'COR-OFF'}),
      item('q2', '/animales', {
        '_local_animal_id': animalOffline,
        '_local_corral_id': loteOffline,
        'codigo_arete': 'POR-OFF',
      }),
      item('q3', '/pesajes/manual', {'_local_animal_id': animalOffline, 'peso_kg': 40.5}),
      item('q4', '/pesajes/manual', {'_local_animal_id': hashAnimalServidor, 'peso_kg': 80.0}),
      item('q5', '/sanidad/tratamientos', {'_local_animal_id': animalOfflineSincronizado}),
      item('q6', '/pesajes/manual', {'_local_animal_id': 999, 'peso_kg': 1.0},
          status: 'enviado'),
      item('q7', '/reproduccion/partos', {
        '_local_animal_id': animalOfflineSincronizado,
        '_local_corral_id': hashCorralServidor,
      }),
      ...?colaExtra,
    ];
    return {
      lotesKey: jsonEncode(lotes),
      animalesKey: jsonEncode(animales),
      colaKey: jsonEncode(cola),
    };
  }

  Future<SharedPreferences> prefsCon(Map<String, Object> valores) async {
    SharedPreferences.setMockInitialValues(valores);
    return SharedPreferences.getInstance();
  }

  Map<String, dynamic> porId(List<Map<String, dynamic>> lista, String id) =>
      lista.firstWhere((m) => m['id'] == id);

  test('migra el corral numérico de las raciones v1 sin perder registros',
      () async {
    const endpoint = '/alimentacion/raciones';
    final valores = estadoV1(colaExtra: [
      item('r1', endpoint, {'corral_id': '$loteOffline', 'cantidad_kg': 2}),
      item('r2', '/api/v1$endpoint', {'corral_id': '$hashCorralServidor'}),
      item('r3', endpoint, {'corral_id': '999'}),
      item('r4', endpoint, {'corral_id': corralServidor}),
      item('r5', endpoint, {'corral_id': '$loteOffline'}, status: 'enviado'),
    ]);
    final prefs = await prefsCon(valores);
    final migracion = MigracionCacheV2(prefs, generarUuid: generador());
    await migracion.ejecutar();

    final cola = leer(prefs, colaKey);
    final ref = leer(prefs, lotesKey)
        .singleWhere((l) => l['legacy_int_id'] == loteOffline)['id'];
    expect(porId(cola, 'r1')['payload'], {
      '_local_corral_ref': ref,
      'cantidad_kg': 2,
      'id_local': 'r1',
    });
    expect(porId(cola, 'r2')['payload']['corral_id'], corralServidor);
    final irresoluble = porId(cola, 'r3');
    expect(irresoluble['status'], 'error');
    expect(irresoluble['errorMessage'], contains('referencia antigua #999'));
    expect(irresoluble['payload']['_local_corral_id'], 999);
    expect(irresoluble['payload'].containsKey('corral_id'), isFalse);
    expect(porId(cola, 'r4')['payload']['corral_id'], corralServidor);
    expect(porId(cola, 'r5')['payload']['corral_id'], '$loteOffline');
    expect(prefs.getString(MigracionCacheV2.claveRespaldoCola), valores[colaKey]);
  });

  test('respalda una cola que solo contiene raciones v1 irresolubles', () async {
    final raw = jsonEncode([
      item('r1', '/alimentacion/raciones', {'corral_id': '12345'}),
    ]);
    final prefs = await prefsCon({colaKey: raw});
    final migracion = MigracionCacheV2(prefs);
    final resultado = await migracion.ejecutar();

    expect(resultado.itemsEnError, 1);
    expect(leer(prefs, colaKey).single['status'], 'error');
    expect(prefs.getString(MigracionCacheV2.claveRespaldoCola), raw);
  });

  group('caché de corrales y animales', () {
    test('UUID del servidor pasa a ser el id; los offline reciben UUID v4 y legacy_int_id',
        () async {
      final prefs = await prefsCon(estadoV1());
      await MigracionCacheV2(prefs, generarUuid: generador()).ejecutar();

      final lotes = leer(prefs, lotesKey);
      expect(lotes[0]['id'], corralServidor);
      expect(lotes[0].containsKey('legacy_int_id'), isFalse);
      final loteLocal = lotes[1];
      expect(loteLocal['id'], isA<String>());
      expect(loteLocal['id'], loteLocal['local_ref']);
      expect(loteLocal['uuid'], isNull);
      expect(loteLocal['legacy_int_id'], loteOffline);

      final animales = leer(prefs, animalesKey);
      expect(animales[0]['id'], animalServidor);
      expect(animales[0]['lote_id'], corralServidor);
      expect(animales[0].containsKey('lote'), isFalse);

      final local = animales[1];
      expect(local['id'], local['local_ref']);
      expect(local['uuid'], isNull);
      expect(local['legacy_int_id'], animalOffline);
      expect(local['lote_id'], loteLocal['id'], reason: 'el corral local se enlaza por su UUID local');

      final sincronizado = animales[2];
      expect(sincronizado['id'], animalSincronizado);
      expect(sincronizado['legacy_int_id'], animalOfflineSincronizado);
      expect(sincronizado.containsKey('local_ref'), isFalse);

      // Los modelos leen la caché v2 con identidad String.
      final modeloLote = LoteModel.fromJson(loteLocal);
      expect(modeloLote.id, loteLocal['id']);
      expect(modeloLote.uuid, isNull);
      final modeloAnimal = PorcinoModel.fromJson(local);
      expect(modeloAnimal.id, local['id']);
      expect(modeloAnimal.loteId, loteLocal['id']);
      expect(modeloAnimal.pendienteDeSincronizar, isTrue);
      expect(PorcinoModel.fromJson(animales[0]).uuid, animalServidor);
    });
  });

  group('cola offline', () {
    test('resuelve al UUID del servidor o a _local_*_ref según el origen', () async {
      final prefs = await prefsCon(estadoV1());
      final resultado =
          await MigracionCacheV2(prefs, generarUuid: generador()).ejecutar();
      final lotes = leer(prefs, lotesKey);
      final animales = leer(prefs, animalesKey);
      final refLote = lotes[1]['id'] as String;
      final refAnimal = animales[1]['id'] as String;
      final cola = leer(prefs, colaKey);

      // Altas: su identidad propia pasa a _local_*_ref (la del registro en caché).
      final q1 = porId(cola, 'q1')['payload'] as Map<String, dynamic>;
      expect(q1['_local_corral_ref'], refLote);
      expect(q1.containsKey('_local_corral_id'), isFalse);
      final q2 = porId(cola, 'q2')['payload'] as Map<String, dynamic>;
      expect(q2['_local_animal_ref'], refAnimal);
      expect(q2['_local_corral_ref'], refLote);
      expect(q2.containsKey('_local_animal_id'), isFalse);

      // Referencia a un animal creado sin conexión → UUID local.
      final q3 = porId(cola, 'q3')['payload'] as Map<String, dynamic>;
      expect(q3['_local_animal_ref'], refAnimal);
      expect(q3.containsKey('id_cerdo'), isFalse);

      // Referencias a registros que el servidor ya conoce → UUID del servidor.
      final q4 = porId(cola, 'q4')['payload'] as Map<String, dynamic>;
      expect(q4['id_cerdo'], animalServidor);
      expect(q4.containsKey('_local_animal_id'), isFalse);
      final q5 = porId(cola, 'q5')['payload'] as Map<String, dynamic>;
      expect(q5['animal_id'], animalSincronizado);
      final q7 = porId(cola, 'q7')['payload'] as Map<String, dynamic>;
      expect(q7['hembra_id'], animalSincronizado);
      expect(q7['corral_maternidad_id'], corralServidor);
      expect(q7.keys.where((k) => k.startsWith('_local_')), isEmpty);

      for (final i in cola.where((i) => i['id'] != 'q6')) {
        expect(i['status'], 'pendiente', reason: '${i['id']} no debe quedar en error');
      }
      expect(resultado.itemsEnError, 0);
      expect(resultado.itemsResueltosServidor, 3); // q4, q5, q7
      expect(resultado.itemsConReferenciaLocal, 2); // q2 (corral), q3
    });

    test('conserva id_local, ids de elemento y los elementos enviados intactos', () async {
      final v1 = estadoV1();
      final original = (jsonDecode(v1[colaKey] as String) as List)
          .cast<Map<String, dynamic>>();
      final prefs = await prefsCon(v1);
      await MigracionCacheV2(prefs, generarUuid: generador()).ejecutar();
      final cola = leer(prefs, colaKey);

      expect(cola.map((i) => i['id']), original.map((i) => i['id']));
      for (var i = 0; i < cola.length; i++) {
        expect(cola[i]['idLocal'], original[i]['idLocal']);
        expect((cola[i]['payload'] as Map)['id_local'],
            (original[i]['payload'] as Map)['id_local']);
      }
      expect(porId(cola, 'q6'), porId(original, 'q6'),
          reason: 'un elemento enviado no se modifica');
    });

    test('referencia irresoluble: no se borra, queda en error con mensaje visible', () async {
      final prefs = await prefsCon(estadoV1(colaExtra: [
        item('q8', '/pesajes/manual', {'_local_animal_id': 424242, 'peso_kg': 12.0}),
      ]));
      final resultado =
          await MigracionCacheV2(prefs, generarUuid: generador()).ejecutar();
      final q8 = porId(leer(prefs, colaKey), 'q8');

      expect(q8['status'], 'error');
      expect(q8['errorMessage'], contains('no se pudo identificar el animal'));
      expect(q8['errorMessage'], contains('#424242'));
      expect((q8['payload'] as Map)['_local_animal_id'], 424242);
      expect((q8['payload'] as Map)['peso_kg'], 12.0);
      expect(resultado.itemsEnError, 1);
      // Queda un elemento v1 pendiente → el respaldo se conserva.
      expect(resultado.respaldoConservado, isTrue);
    });

    test('colisión: dos UUID con los mismos 8 hex no se asignan a ninguno', () async {
      const uuidA = 'abcdef12-0000-4000-8000-00000000000a';
      const uuidB = 'abcdef12-ffff-4fff-8fff-00000000000b';
      final colision = int.parse('abcdef12', radix: 16);
      final prefs = await prefsCon({
        animalesKey: jsonEncode([
          {'id': uuidA, 'uuid': uuidA, 'lote': 1, 'codigo_arete': 'A'},
          {'id': uuidB, 'uuid': uuidB, 'lote': 1, 'codigo_arete': 'B'},
          {'id': animalServidor, 'uuid': animalServidor, 'lote': 1, 'codigo_arete': 'C'},
        ]),
        colaKey: jsonEncode([
          item('c1', '/pesajes/manual', {'_local_animal_id': colision, 'peso_kg': 55.0}),
          item('c2', '/sanidad/tratamientos', {'_local_animal_id': colision}),
          item('c3', '/pesajes/manual', {'_local_animal_id': hashAnimalServidor}),
        ]),
      });
      await MigracionCacheV2(prefs, generarUuid: generador()).ejecutar();
      final cola = leer(prefs, colaKey);

      for (final id in ['c1', 'c2']) {
        final i = porId(cola, id);
        final p = i['payload'] as Map<String, dynamic>;
        expect(i['status'], 'error', reason: id);
        expect(p.containsKey('id_cerdo'), isFalse, reason: id);
        expect(p.containsKey('animal_id'), isFalse, reason: id);
        expect(p['_local_animal_id'], colision, reason: id);
      }
      expect((porId(cola, 'c3')['payload'] as Map)['id_cerdo'], animalServidor);
      expect(porId(cola, 'c3')['status'], 'pendiente');
    });

    test('alta en cola sin registro en caché: sus dependientes usan su UUID local', () async {
      const n = 1732955555;
      final prefs = await prefsCon({
        colaKey: jsonEncode([
          item('a1', '/animales', {'_local_animal_id': n, 'codigo_arete': 'X'}),
          item('a2', '/pesajes/manual', {'_local_animal_id': n, 'peso_kg': 9.0}),
        ]),
      });
      await MigracionCacheV2(prefs, generarUuid: generador()).ejecutar();
      final cola = leer(prefs, colaKey);
      final ref = (porId(cola, 'a1')['payload'] as Map)['_local_animal_ref'];
      expect(ref, isA<String>());
      expect((porId(cola, 'a2')['payload'] as Map)['_local_animal_ref'], ref);
      expect(porId(cola, 'a2')['status'], 'pendiente');
    });
  });

  group('versión, respaldo e idempotencia', () {
    test('respaldo literal de la cola v1; se borra si no quedan elementos v1', () async {
      final v1 = estadoV1();
      final prefs = await prefsCon(v1);
      final resultado =
          await MigracionCacheV2(prefs, generarUuid: generador()).ejecutar();

      expect(prefs.getInt(MigracionCacheV2.claveVersion), 2);
      expect(resultado.ejecutada, isTrue);
      // Todo se resolvió → el respaldo ya no hace falta.
      expect(prefs.containsKey(MigracionCacheV2.claveRespaldoCola), isFalse);
      expect(resultado.respaldoConservado, isFalse);
    });

    test('con elementos v1 pendientes el respaldo es la cola literal y se borra después',
        () async {
      final v1 = estadoV1(colaExtra: [
        item('q8', '/pesajes/manual', {'_local_animal_id': 424242}),
      ]);
      final prefs = await prefsCon(v1);
      await MigracionCacheV2(prefs, generarUuid: generador()).ejecutar();
      expect(prefs.getString(MigracionCacheV2.claveRespaldoCola), v1[colaKey]);

      // Mientras siga pendiente, cada arranque conserva el respaldo.
      var r = await MigracionCacheV2(prefs).ejecutar();
      expect(r.ejecutada, isFalse);
      expect(r.respaldoConservado, isTrue);

      // El operario elimina el elemento en error → el siguiente arranque lo borra.
      final cache = LocalCacheService(prefs);
      await cache.removeSyncItem('q8');
      r = await MigracionCacheV2(prefs).ejecutar();
      expect(r.respaldoConservado, isFalse);
      expect(prefs.containsKey(MigracionCacheV2.claveRespaldoCola), isFalse);
    });

    test('correr la migración dos veces da exactamente el mismo estado', () async {
      final prefs = await prefsCon(estadoV1(colaExtra: [
        item('q8', '/pesajes/manual', {'_local_animal_id': 424242}),
      ]));
      await MigracionCacheV2(prefs, generarUuid: generador('a')).ejecutar();
      final tras1 = estado(prefs);

      // Segunda ejecución normal (versión 2 guardada).
      final r2 = await MigracionCacheV2(prefs, generarUuid: generador('b')).ejecutar();
      expect(r2.ejecutada, isFalse);
      expect(estado(prefs), tras1);

      // Incluso si se pierde la marca de versión, la transformación es idempotente
      // (y no genera UUID nuevos: el generador 'c' nunca aparece).
      await prefs.remove(MigracionCacheV2.claveVersion);
      final r3 = await MigracionCacheV2(prefs, generarUuid: generador('c')).ejecutar();
      expect(r3.ejecutada, isTrue);
      expect(estado(prefs), tras1);
      expect(jsonEncode(estado(prefs)), isNot(contains('cccccccc')));
    });

    test('instalación nueva: solo guarda la versión', () async {
      final prefs = await prefsCon({});
      await MigracionCacheV2(prefs).ejecutar();
      expect(estado(prefs), {MigracionCacheV2.claveVersion: 2});
    });
  });
}
