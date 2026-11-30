import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:porcitech_mobile/src/core/storage/local_cache_service.dart';
import 'package:porcitech_mobile/src/core/utils/fechas.dart';
import 'package:porcitech_mobile/src/features/health_record/data/datasources/health_remote_datasource.dart';
import 'package:porcitech_mobile/src/features/health_record/data/repositories/health_repository_impl.dart';
import 'package:porcitech_mobile/src/features/reproduction/data/datasources/reproduction_remote_datasource.dart';
import 'package:porcitech_mobile/src/features/reproduction/data/repositories/reproduction_repository_impl.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/data/datasources/weight_remote_datasource.dart';
import 'package:porcitech_mobile/src/features/weight_estimation/data/repositories/weight_repository_impl.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Remotos que no deben llamarse: los repositorios trabajan en modo offline.
class _SinRed implements WeightRemoteDataSource, HealthRemoteDataSource, ReproductionRemoteDataSource {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('No debe llamarse al servidor en modo offline');
}

/// D5-MOV: instantes en UTC con `Z`; fechas de solo día sin cambios.
void main() {
  const animal = '0a1b2c3d-2222-4222-8222-222222222222';
  // Hora local "de pared" (sin zona): debe salir convertida a UTC.
  final local = DateTime(2026, 11, 30, 7, 15, 30);

  late LocalCacheService cache;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    cache = LocalCacheService(await SharedPreferences.getInstance());
    await cache.setOfflineMode(true);
  });

  Map<String, dynamic> ultimoPayload() =>
      cache.getOfflineQueue().last['payload'] as Map<String, dynamic>;

  void esUtc(Object? valor, DateTime esperado) {
    expect(valor, isA<String>());
    final texto = valor! as String;
    expect(texto, endsWith('Z'));
    expect(DateTime.parse(texto).isAtSameMomentAs(esperado), isTrue);
  }

  test('instanteUtc convierte a UTC y termina en Z', () {
    final texto = instanteUtc(local);
    expect(texto, endsWith('Z'));
    expect(DateTime.parse(texto).isAtSameMomentAs(local), isTrue);
    expect(instanteUtc(DateTime.utc(2026, 1, 2, 3, 4, 5)), '2026-01-02T03:04:05.000Z');
  });

  test('pesaje manual: tiempo en UTC', () async {
    final repo = WeightRepositoryImpl(remoteDataSource: _SinRed(), cacheService: cache);
    await repo.registrarPesaje(
      porcinoId: animal,
      animalUuid: animal,
      peso: 80,
      fecha: local,
      tipo: 'manual',
    );
    esUtc(ultimoPayload()['tiempo'], local);
  });

  test('foto encolada: tiempo_captura en UTC con la hora de la captura', () async {
    final repo = WeightRepositoryImpl(remoteDataSource: _SinRed(), cacheService: cache);
    await repo.estimarPesoPorIa(
      porcinoId: animal,
      animalUuid: animal,
      imagenCenital: File('foto_inexistente.jpg'),
      tiempoCaptura: local,
    );
    esUtc(ultimoPayload()['tiempo_captura'], local);
  });

  test('tratamiento sanitario: fecha_tratamiento en UTC', () async {
    final repo = HealthRepositoryImpl(remoteDataSource: _SinRed(), cacheService: cache);
    await repo.registrarEventoSanitario(
      porcinoId: animal,
      animalUuid: animal,
      tipo: 'vacuna',
      medicamento: 'Vacuna X',
      loteBiologico: 'L-1',
      dosisMl: 2,
      viaAplicacion: 'Intramuscular',
      fecha: local,
      diasRetiro: 0,
    );
    esUtc(ultimoPayload()['fecha_tratamiento'], local);
  });

  test('parto: fecha_parto en UTC; servicio y destete siguen como solo día', () async {
    final repo = ReproductionRepositoryImpl(remoteDataSource: _SinRed(), cacheService: cache);
    await repo.registrarParto(
      porcinoId: animal,
      hembraUuid: animal,
      fecha: local,
      nacidosVivos: 10,
      nacidosMuertos: 0,
      momias: 0,
      pesoTotalCamadaKg: 14,
    );
    esUtc(ultimoPayload()['fecha_parto'], local);

    await repo.registrarServicio(
      porcinoId: animal,
      hembraUuid: animal,
      hembraArete: 'CERDA-1',
      tipoServicio: 'monta_natural',
      fechaServicio: local,
    );
    expect(ultimoPayload()['fecha_servicio'], '2026-11-30');

    await repo.registrarDestete(
      porcinoId: animal,
      hembraUuid: animal,
      hembraArete: 'CERDA-1',
      fechaDestete: local,
      lechonesDestetados: 9,
      pesoTotalKg: 60,
    );
    expect(ultimoPayload()['fecha_destete'], '2026-11-30');
  });
}
