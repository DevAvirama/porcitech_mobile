import 'package:flutter_test/flutter_test.dart';
import 'package:porcitech_mobile/src/features/dashboard/data/models/dashboard_summary_model.dart';

void main() {
  test('conserva los KPI nulos del servidor y de la caché', () {
    final summary = DashboardSummaryModel.fromJson({
      'peso_promedio_granja_kg': null,
      'gmd_promedio_kg': null,
      'gdp_promedio': 820,
    });

    expect(summary.pesoPromedioGranjaKg, isNull);
    expect(summary.gdpPromedioGramoDia, isNull);
    final cache = summary.toJson();
    expect(cache['peso_promedio_granja_kg'], isNull);
    expect(cache['gdp_promedio'], isNull);
    final restored = DashboardSummaryModel.fromJson(cache);
    expect(restored.pesoPromedioGranjaKg, isNull);
    expect(restored.gdpPromedioGramoDia, isNull);
  });

  test('mantiene el peso numérico y convierte la GMD de kg/día a g/día', () {
    final summary = DashboardSummaryModel.fromJson({
      'peso_promedio_granja_kg': 72,
      'gmd_promedio_kg': 0.82,
    });

    expect(summary.pesoPromedioGranjaKg, 72.0);
    expect(summary.gdpPromedioGramoDia, closeTo(820.0, 0.001));
  });

  test('conserva un cero real y lee la caché anterior en g/día', () {
    final summary = DashboardSummaryModel.fromJson({
      'peso_promedio_granja_kg': 0,
      'gmd_promedio_kg': 0,
    });

    expect(summary.pesoPromedioGranjaKg, 0.0);
    expect(summary.gdpPromedioGramoDia, 0.0);
    expect(
      DashboardSummaryModel.fromJson({'gdp_promedio': 3}).gdpPromedioGramoDia,
      3.0,
    );
  });
}
