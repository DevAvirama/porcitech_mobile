import 'package:equatable/equatable.dart';

/// D7-MOV / V11-MOV: límites de peso y flags de persistencia IA que aplica el
/// servidor (`GET /pesajes/limites`).
///
/// Se guarda en caché para validar sin red; si nunca se descargó se usa
/// [LimitesPesaje.respaldo] (0,5–500 kg y `movil_pesaje_ia_persistir: false`).
class LimitesPesaje extends Equatable {
  final double pesoMinKg;
  final double pesoMaxKg;
  final int? margenFuturoCapturaMin;
  final String? zonaHorariaGranja;
  final bool movilPesajeIaPersistir;

  /// `true` si los valores son el respaldo local y no vienen del servidor.
  final bool esRespaldo;

  const LimitesPesaje({
    required this.pesoMinKg,
    required this.pesoMaxKg,
    this.margenFuturoCapturaMin,
    this.zonaHorariaGranja,
    this.movilPesajeIaPersistir = false,
    this.esRespaldo = false,
  });

  static const LimitesPesaje respaldo = LimitesPesaje(
    pesoMinKg: 0.5,
    pesoMaxKg: 500.0,
    movilPesajeIaPersistir: false,
    esRespaldo: true,
  );

  /// `true` cuando las fotos de IA son solo vista previa de referencia
  /// (`movil_pesaje_ia_persistir == false`).
  bool get modoRecoleccion => !movilPesajeIaPersistir;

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
      movilPesajeIaPersistir: json['movil_pesaje_ia_persistir'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'peso_min_kg': pesoMinKg,
        'peso_max_kg': pesoMaxKg,
        'margen_futuro_captura_min': margenFuturoCapturaMin,
        'zona_horaria_granja': zonaHorariaGranja,
        'movil_pesaje_ia_persistir': movilPesajeIaPersistir,
      };

  @override
  List<Object?> get props => [
        pesoMinKg,
        pesoMaxKg,
        margenFuturoCapturaMin,
        zonaHorariaGranja,
        movilPesajeIaPersistir,
        esRespaldo,
      ];
}
