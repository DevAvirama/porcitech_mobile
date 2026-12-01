import 'package:equatable/equatable.dart';

/// D7-MOV: rango de peso que acepta el servidor (`GET /pesajes/limites`).
///
/// Se guarda en caché para validar sin red; si nunca se descargó se usa
/// [LimitesPesaje.respaldo] (0,5–500 kg, los mismos valores del backend).
class LimitesPesaje extends Equatable {
  final double pesoMinKg;
  final double pesoMaxKg;
  final int? margenFuturoCapturaMin;
  final String? zonaHorariaGranja;

  /// `true` si los valores son el respaldo local y no vienen del servidor.
  final bool esRespaldo;

  const LimitesPesaje({
    required this.pesoMinKg,
    required this.pesoMaxKg,
    this.margenFuturoCapturaMin,
    this.zonaHorariaGranja,
    this.esRespaldo = false,
  });

  static const LimitesPesaje respaldo = LimitesPesaje(
    pesoMinKg: 0.5,
    pesoMaxKg: 500.0,
    esRespaldo: true,
  );

  /// Rango cerrado, igual que `peso_en_rango` del backend.
  bool admite(double pesoKg) => pesoKg >= pesoMinKg && pesoKg <= pesoMaxKg;

  /// Lee la respuesta del servidor (o la caché); `null` si no es válida.
  static LimitesPesaje? fromJson(dynamic json) {
    if (json is! Map) return null;
    final min = (json['peso_min_kg'] as num?)?.toDouble();
    final max = (json['peso_max_kg'] as num?)?.toDouble();
    if (min == null || max == null || min <= 0 || max <= min) return null;
    return LimitesPesaje(
      pesoMinKg: min,
      pesoMaxKg: max,
      margenFuturoCapturaMin: (json['margen_futuro_captura_min'] as num?)?.toInt(),
      zonaHorariaGranja: json['zona_horaria_granja']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'peso_min_kg': pesoMinKg,
        'peso_max_kg': pesoMaxKg,
        'margen_futuro_captura_min': margenFuturoCapturaMin,
        'zona_horaria_granja': zonaHorariaGranja,
      };

  @override
  List<Object?> get props =>
      [pesoMinKg, pesoMaxKg, margenFuturoCapturaMin, zonaHorariaGranja, esRespaldo];
}
