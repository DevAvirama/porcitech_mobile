import '../../domain/entities/porcino_entity.dart';

/// Porcino con identidad UUID en texto (D8).
///
/// Formato en caché (`porcitech_cached_animals`, esquema v2): `id` es el UUID del
/// servidor o un UUID v4 local; `uuid` es el del servidor (`null` si el animal
/// se creó sin conexión); `corral_id` es el UUID del corral en el servidor y
/// `lote_id` el id del corral en la app (UUID del servidor o local).
class PorcinoModel extends PorcinoEntity {
  /// UUID v4 local con el que la cola offline se refiere a este animal.
  final String? localRef;

  /// ID entero que tenía el animal en el esquema v1 (solo trazabilidad).
  final int? legacyIntId;

  const PorcinoModel({
    required super.id,
    super.uuid,
    super.corralUuid,
    required super.codigo,
    super.codigoQr,
    super.nombreAlias,
    required super.raza,
    required super.sexo,
    required super.fechaNacimiento,
    required super.loteId,
    required super.loteNombre,
    required super.pesoActual,
    required super.estadoSanitario,
    required super.fase,
    required super.gdpActualGramoDia,
    required super.diasEnFase,
    super.medicacionActiva,
    super.diasRetiroRestantes = 0,
    super.fechaFinRetiro,
    super.curvaCrecimiento = const [],
    this.localRef,
    this.legacyIntId,
  });

  static String? _textoNoVacio(dynamic raw) {
    final v = raw?.toString().trim();
    return (v == null || v.isEmpty) ? null : v;
  }

  static String _formatFase(String rawFase) {
    final lower = rawFase.trim().toLowerCase();
    switch (lower) {
      case 'ceba':
      case 'engorde':
        return 'Ceba';
      case 'gestacion':
      case 'gestación':
        return 'Gestación';
      case 'maternidad':
      case 'lactante':
        return 'Maternidad';
      case 'precebo':
      case 'destete':
        return 'Precebo';
      case 'levante':
        return 'Levante';
      case 'cuarentena':
        return 'Cuarentena';
      case 'enfermo':
        return 'Enfermo';
      default:
        if (rawFase.isEmpty) return 'Ceba';
        return rawFase[0].toUpperCase() + rawFase.substring(1);
    }
  }

  static String _formatSexo(String rawSexo) {
    final lower = rawSexo.trim().toLowerCase();
    if (lower.contains('castrado')) return 'Macho Castrado';
    if (lower.contains('macho')) return 'Macho';
    return 'Hembra';
  }

  factory PorcinoModel.fromJson(Map<String, dynamic> json) {
    final rawCurva = json['curva_crecimiento'] as List<dynamic>? ?? [];
    final curva = rawCurva.map((item) {
      final m = item as Map<String, dynamic>;
      return PesoHistoricoItem(
        fecha: DateTime.tryParse(
              m['tiempo']?.toString() ?? m['fecha']?.toString() ?? '',
            ) ??
            DateTime.now(),
        pesoKg: (m['peso_kg'] as num?)?.toDouble() ??
            (m['peso'] as num?)?.toDouble() ??
            0.0,
        metodo: m['metodo']?.toString() ?? 'manual',
      );
    }).toList();

    final double currentPeso = (json['peso_actual_kg'] as num?)?.toDouble() ??
        (json['peso_actual'] as num?)?.toDouble() ??
        (json['peso'] as num?)?.toDouble() ??
        0.0;

    final List<PesoHistoricoItem> curvaFinal = curva.isNotEmpty
        ? curva
        : (currentPeso > 0
            ? [
                PesoHistoricoItem(
                  fecha: DateTime.tryParse(json['created_at']?.toString() ?? '') ??
                      DateTime.now(),
                  pesoKg: currentPeso,
                  metodo: 'manual',
                ),
              ]
            : const []);

    final id = json['id']?.toString().trim() ?? '';
    // Las respuestas del servidor solo traen `id` (UUID); la caché v2 escribe
    // siempre `uuid` (null para animales que solo existen en el teléfono).
    final String? uuid = json.containsKey('uuid')
        ? _textoNoVacio(json['uuid'])
        : _textoNoVacio(id);
    final String? corralUuid =
        _textoNoVacio(json['corral_id'] ?? json['corralUuid']);
    final String loteId =
        corralUuid ?? _textoNoVacio(json['lote_id']) ?? '';

    final rawEstado = json['estado']?.toString() ?? '';
    final estadoSanitario = json['estado_sanitario'] as String? ??
        (rawEstado.toLowerCase() == 'enfermo'
            ? 'Enfermo'
            : (rawEstado.toLowerCase() == 'cuarentena' ? 'En Tratamiento' : 'Sano'));

    final fechaNac = DateTime.tryParse(json['fecha_nacimiento']?.toString() ?? '') ??
        DateTime.now().subtract(const Duration(days: 90));
    final int edadDias = DateTime.now().difference(fechaNac).inDays.clamp(1, 3650);
    final double gdpCalculada = (json['gdp_actual'] as num?)?.toDouble() ??
        (currentPeso > 1.5 ? ((currentPeso - 1.4) * 1000.0 / edadDias).clamp(150.0, 1200.0) : 0.0);

    final codigoArete =
        json['codigo_arete'] as String? ?? json['codigo'] as String? ?? 'POR-001';

    return PorcinoModel(
      id: id.isNotEmpty ? id : (uuid ?? ''),
      uuid: uuid,
      corralUuid: corralUuid,
      codigo: codigoArete,
      codigoQr: json['codigo_qr'] as String? ?? 'QR-$codigoArete',
      nombreAlias: json['nombre_alias'] as String?,
      raza: json['raza'] as String? ?? 'Landrace',
      sexo: _formatSexo(json['sexo']?.toString() ?? 'Hembra'),
      fechaNacimiento: fechaNac,
      loteId: loteId,
      loteNombre: json['corral_codigo'] as String? ??
          json['lote_nombre'] as String? ??
          'Sin corral asignado',
      pesoActual: currentPeso,
      estadoSanitario: estadoSanitario,
      fase: _formatFase(json['fase']?.toString() ?? rawEstado),
      gdpActualGramoDia: gdpCalculada,
      diasEnFase: json['dias_en_ceba'] as int? ??
          json['dias_en_fase'] as int? ??
          edadDias.clamp(1, 180),
      medicacionActiva: json['medicacion_activa'] as String?,
      diasRetiroRestantes: json['dias_retiro'] as int? ?? 0,
      fechaFinRetiro: json['fecha_fin_retiro'] != null
          ? DateTime.tryParse(json['fecha_fin_retiro'].toString())
          : null,
      curvaCrecimiento: curvaFinal,
      localRef: _textoNoVacio(json['local_ref']),
      legacyIntId: (json['legacy_int_id'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'uuid': uuid,
      'local_ref': ?localRef,
      'legacy_int_id': ?legacyIntId,
      'corral_id': corralUuid,
      'codigo_arete': codigo,
      'codigo': codigo,
      'codigo_qr': codigoQr,
      'nombre_alias': nombreAlias,
      'raza': raza,
      'sexo': sexo,
      'fecha_nacimiento': fechaNacimiento.toIso8601String().split('T').first,
      'lote_id': loteId,
      'lote_nombre': loteNombre,
      'corral_codigo': loteNombre,
      'peso_actual_kg': pesoActual,
      'peso_actual': pesoActual,
      'estado_sanitario': estadoSanitario,
      'fase': fase,
      'estado': fase.toLowerCase(),
      'gdp_actual': gdpActualGramoDia,
      'dias_en_ceba': diasEnFase,
      'medicacion_activa': medicacionActiva,
      'dias_retiro': diasRetiroRestantes,
      'fecha_fin_retiro': fechaFinRetiro?.toIso8601String(),
      'curva_crecimiento': curvaCrecimiento
          .map((c) => {
                'fecha': c.fecha.toIso8601String(),
                'peso_kg': c.pesoKg,
                'metodo': c.metodo,
              })
          .toList(),
    };
  }
}
