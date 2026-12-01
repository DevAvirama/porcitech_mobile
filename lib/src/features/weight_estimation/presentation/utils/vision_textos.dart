import 'package:porcitech_mobile/src/core/errors/failures.dart';

/// Textos legibles de la respuesta de visión y de los errores de pesaje (V9).
/// Equivalen a `visionEtiquetas.js` y `erroresPesaje.js` del cliente web.

const Map<String, String> _metodosCalibracion = {
  'aruco_en_vivo': 'Marcador ArUco en la imagen',
  'aruco_guardado': 'Calibración guardada de la cámara',
  'manual_parametro': 'Escala manual (px/cm)',
  'adaptativo_movil': 'Escala estimada sin marcador',
  'fabrica_cenital': 'Escala de fábrica (sin calibrar)',
  'no_registrado': 'Calibración no registrada',
};

String etiquetaMetodoCalibracion(String? metodo) {
  if (metodo == null || metodo.trim().isEmpty) return 'Calibración no informada';
  return _metodosCalibracion[metodo] ?? metodo;
}

/// Confianza en porcentaje, o "—" si el servidor no la informó.
String textoConfianza(double? confianza) =>
    confianza == null ? '—' : '${(confianza * 100).round()}%';

/// Qué debe hacer el operario ante cada `codigo` de error del backend.
const Map<String, String> _guiasPorCodigo = {
  'vista_no_cenital':
      'Solo se acepta la vista cenital: toma la foto desde arriba del lomo.',
  'tres_cuartos': 'La foto parece tomada en ángulo: tómala desde arriba del lomo.',
  'marcador_no_detectado':
      'No se detectó el marcador ArUco: déjalo completo y visible en la foto.',
  'escala_no_determinable':
      'No hay una escala medida: incluye el marcador ArUco en la foto.',
  'canal_termico': 'El canal térmico no sirve para pesar: usa la cámara normal.',
  'cerdo_en_borde': 'El cerdo toca el borde de la foto: encuádralo completo.',
  'cerdos_en_contacto': 'Hay cerdos en contacto: separa al animal antes de la foto.',
  'multiples_cerdos': 'Hay más de un cerdo en la foto: deja solo al animal que se pesa.',
  'sin_deteccion': 'No se detectó ningún cerdo: revisa el encuadre y la luz.',
  'area_insuficiente': 'El cerdo se ve muy pequeño: acércate un poco más.',
  'animal_inactivo': 'El animal ya no está activo en la granja: no admite pesajes.',
  'corral_requerido': 'El animal no tiene corral asignado: asígnale uno antes de pesar.',
  'peso_fuera_de_rango': 'El peso está fuera del rango aceptado por el servidor.',
  'tiempo_captura_futuro':
      'La hora de la foto está en el futuro: revisa la fecha y hora del celular.',
  'pesaje_anulado': 'Ese pesaje fue anulado y no se vuelve a registrar.',
  'persistencia_ia_deshabilitada':
      'El guardado de estimaciones por IA está deshabilitado en el servidor.',
};

String? guiaParaCodigo(String? codigo) =>
    codigo == null ? null : _guiasPorCodigo[codigo];

/// Mensaje para el operario: la guía del `codigo` (si se conoce) seguida del
/// `detail` legible del servidor.
String mensajeParaFallo(Failure fallo) {
  final guia = guiaParaCodigo(fallo.codigo);
  final detalle = fallo.message.trim();
  if (guia == null) return detalle;
  if (detalle.isEmpty || detalle == guia) return guia;
  return '$guia\n$detalle';
}
