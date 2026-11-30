import '../../domain/entities/porcino_entity.dart';

/// Corral / lote con identidad UUID en texto (D8).
///
/// Formato en caché (`porcitech_cached_lotes`, esquema v2): `id` es el UUID del
/// servidor o un UUID v4 local; `uuid` es el del servidor (`null` si el corral
/// se creó sin conexión y aún no se sincroniza); `local_ref` y `legacy_int_id`
/// solo existen en corrales creados en el teléfono.
class LoteModel extends LoteEntity {
  /// UUID v4 local con el que la cola offline se refiere a este corral.
  final String? localRef;

  /// ID entero que tenía el corral en el esquema v1 (solo trazabilidad).
  final int? legacyIntId;

  const LoteModel({
    required super.id,
    super.uuid,
    required super.codigo,
    required super.nombre,
    required super.fase,
    required super.cantidadPorcinos,
    super.capacidadMaxima = 25,
    required super.pesoPromedio,
    required super.galpon,
    super.activo = true,
    this.localRef,
    this.legacyIntId,
  });

  factory LoteModel.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    // Las respuestas del servidor solo traen `id` (UUID); la caché v2 escribe
    // siempre `uuid` (null para corrales que solo existen en el teléfono).
    final String? uuid = json.containsKey('uuid')
        ? _textoNoVacio(json['uuid'])
        : _textoNoVacio(id);

    final codigo = json['codigo'] as String? ?? 'COR-01';
    final descripcion = json['descripcion'] as String? ??
        json['nombre'] as String? ??
        json['ubicacion_galpon'] as String? ??
        codigo;

    return LoteModel(
      id: id.isNotEmpty ? id : (uuid ?? ''),
      uuid: uuid,
      codigo: codigo,
      nombre: descripcion,
      fase: json['fase'] as String? ?? json['tipo_etapa'] as String? ?? 'ceba',
      cantidadPorcinos: json['ocupacion_actual'] as int? ??
          json['cantidad_porcinos'] as int? ??
          json['cantidad'] as int? ??
          0,
      capacidadMaxima: json['capacidad_maxima'] as int? ?? 25,
      pesoPromedio: (json['peso_promedio_kg'] as num?)?.toDouble() ??
          (json['peso_promedio'] as num?)?.toDouble() ??
          0.0,
      galpon: descripcion,
      activo: json['activo'] as bool? ?? true,
      localRef: _textoNoVacio(json['local_ref']),
      legacyIntId: (json['legacy_int_id'] as num?)?.toInt(),
    );
  }

  static String? _textoNoVacio(dynamic raw) {
    final v = raw?.toString().trim();
    return (v == null || v.isEmpty) ? null : v;
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'uuid': uuid,
      'local_ref': ?localRef,
      'legacy_int_id': ?legacyIntId,
      'codigo': codigo,
      'descripcion': nombre,
      'nombre': nombre,
      'fase': fase,
      'ocupacion_actual': cantidadPorcinos,
      'cantidad_porcinos': cantidadPorcinos,
      'capacidad_maxima': capacidadMaxima,
      'peso_promedio': pesoPromedio,
      'galpon': galpon,
      'activo': activo,
    };
  }
}
