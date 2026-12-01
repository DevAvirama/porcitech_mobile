import 'package:equatable/equatable.dart';

class WeightRecordEntity extends Equatable {
  final String? id; // UUID del registro en el servidor (null si quedó en cola)
  final String porcinoId; // UUID del animal (servidor o local)
  final double peso;
  final DateTime fecha;
  final String tipo; // 'manual' | 'ia'
  final double? gdpCalculada;

  const WeightRecordEntity({
    this.id,
    required this.porcinoId,
    required this.peso,
    required this.fecha,
    required this.tipo,
    this.gdpCalculada,
  });

  @override
  List<Object?> get props => [id, porcinoId, peso, fecha, tipo, gdpCalculada];
}

class IaWeightEstimationResult extends Equatable {
  final String porcinoId;
  final double pesoEstimado;
  final String unidad;
  final String metodo;
  final DateTime fecha;
  final double? confianzaIa;
  final double? areaCm2;
  final double? largoCm;
  final double? anchoCm;
  final String? imagenAnotadaBase64;
  final String? anguloVista;
  final bool persistido;
  final String? idRegistroPersistido;
  final double? pesoActualKg;

  /// V9: cómo se obtuvo la escala (`aruco_en_vivo`, `fabrica_cenital`, …).
  final String? metodoCalibracion;

  /// V9: aviso del servidor sobre la calidad de la estimación.
  final String? advertencia;

  /// D1: el `id_local` ya estaba registrado y el servidor devolvió el previo.
  final bool reintento;

  const IaWeightEstimationResult({
    required this.porcinoId,
    required this.pesoEstimado,
    this.unidad = 'kg',
    this.metodo = 'ia_vision',
    required this.fecha,
    this.confianzaIa,
    this.areaCm2,
    this.largoCm,
    this.anchoCm,
    this.imagenAnotadaBase64,
    this.anguloVista,
    this.persistido = false,
    this.idRegistroPersistido,
    this.pesoActualKg,
    this.metodoCalibracion,
    this.advertencia,
    this.reintento = false,
  });

  @override
  List<Object?> get props => [
        porcinoId,
        pesoEstimado,
        unidad,
        metodo,
        fecha,
        confianzaIa,
        areaCm2,
        largoCm,
        anchoCm,
        imagenAnotadaBase64,
        anguloVista,
        persistido,
        idRegistroPersistido,
        pesoActualKg,
        metodoCalibracion,
        advertencia,
        reintento,
      ];
}
