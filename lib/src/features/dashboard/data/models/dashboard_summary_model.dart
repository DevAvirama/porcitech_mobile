import '../../domain/entities/dashboard_summary_entity.dart';

class DashboardSummaryModel extends DashboardSummaryEntity {
  const DashboardSummaryModel({
    required super.totalPorcinos,
    super.totalCorralesActivos = 0,
    super.pesoPromedioGranjaKg,
    required super.alertasSanitarias,
    super.alertasInventarioStock = 0,
    super.tasaOcupacionPorcentaje = 0.0,
    required super.porcinosEnCeba,
    required super.hembrasGestacion,
    required super.partosMes,
    required super.gdpPromedioGramoDia,
    required super.registrosPendientesSync,
    super.alertas = const [],
    super.actividadReciente = const [],
  });

  factory DashboardSummaryModel.fromJson(
    Map<String, dynamic> json, {
    int pendingSync = 0,
    List<DashboardAlertEntity> alertas = const [],
    List<RecentActivityEntity> actividadReciente = const [],
  }) {
    final dist = (json['distribucion_etapas'] is Map<String, dynamic>)
        ? json['distribucion_etapas'] as Map<String, dynamic>
        : <String, dynamic>{};

    // La API usa kg/día y las copias anteriores de la caché usan g/día.
    final gmdKgDia = json['gmd_promedio_kg'] as num?;
    final gdpGramoDia = json.containsKey('gmd_promedio_kg')
        ? (gmdKgDia == null ? null : gmdKgDia * 1000.0)
        : (json['gdp_promedio'] as num?)?.toDouble();

    final int cebaCount = ((dist['ceba'] as num?)?.toInt() ?? 0) +
        ((dist['engorde'] as num?)?.toInt() ?? 0) +
        ((dist['levante'] as num?)?.toInt() ?? 0);

    final int gestacionCount = ((dist['gestacion'] as num?)?.toInt() ?? 0) +
        ((dist['maternidad'] as num?)?.toInt() ?? 0);

    List<DashboardAlertEntity> parsedAlertas = alertas;
    if (parsedAlertas.isEmpty && json['alertas'] is List) {
      parsedAlertas = (json['alertas'] as List)
          .whereType<Map<String, dynamic>>()
          .map(
            (a) => DashboardAlertEntity(
              id: a['id']?.toString() ?? '',
              nivel: a['nivel']?.toString() ?? 'info',
              modulo: a['modulo']?.toString() ?? 'manejo',
              mensaje: a['mensaje']?.toString() ?? '',
              accionSugerida: a['accion_sugerida']?.toString() ?? '',
            ),
          )
          .toList();
    }

    return DashboardSummaryModel(
      totalPorcinos: (json['total_animales'] as num?)?.toInt() ??
          (json['total_porcinos'] as num?)?.toInt() ??
          0,
      totalCorralesActivos: (json['total_corrales_activos'] as num?)?.toInt() ?? 0,
      pesoPromedioGranjaKg:
          (json['peso_promedio_granja_kg'] as num?)?.toDouble(),
      alertasSanitarias: (json['alertas_sanitarias'] as num?)?.toInt() ?? 0,
      alertasInventarioStock:
          (json['alertas_inventario_stock'] as num?)?.toInt() ?? 0,
      tasaOcupacionPorcentaje:
          (json['tasa_ocupacion_porcentaje'] as num?)?.toDouble() ?? 0.0,
      porcinosEnCeba: cebaCount > 0
          ? cebaCount
          : ((json['porcinos_ceba'] as num?)?.toInt() ?? 0),
      hembrasGestacion: gestacionCount > 0
          ? gestacionCount
          : ((json['hembras_gestacion'] as num?)?.toInt() ?? 0),
      partosMes: (dist['maternidad'] as num?)?.toInt() ??
          (json['partos_mes'] as num?)?.toInt() ??
          0,
      gdpPromedioGramoDia: gdpGramoDia,
      registrosPendientesSync: pendingSync,
      alertas: parsedAlertas,
      actividadReciente: actividadReciente,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'total_animales': totalPorcinos,
      'total_porcinos': totalPorcinos,
      'total_corrales_activos': totalCorralesActivos,
      'peso_promedio_granja_kg': pesoPromedioGranjaKg,
      'alertas_sanitarias': alertasSanitarias,
      'alertas_inventario_stock': alertasInventarioStock,
      'tasa_ocupacion_porcentaje': tasaOcupacionPorcentaje,
      'porcinos_ceba': porcinosEnCeba,
      'hembras_gestacion': hembrasGestacion,
      'partos_mes': partosMes,
      'gdp_promedio': gdpPromedioGramoDia,
      'alertas': alertas
          .map(
            (a) => {
              'id': a.id,
              'nivel': a.nivel,
              'modulo': a.modulo,
              'mensaje': a.mensaje,
              'accion_sugerida': a.accionSugerida,
            },
          )
          .toList(),
    };
  }
}
