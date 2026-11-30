/// D5-MOV: los instantes que viajan al backend van siempre en UTC con `Z`
/// (`2026-11-30T15:04:05.000Z`). Una fecha sin zona la interpreta el servidor
/// como hora de la granja (`ZONA_HORARIA_GRANJA`) y lo registra como aviso.
///
/// Las fechas de solo día (`fecha_servicio`, `fecha_destete`,
/// `fecha_nacimiento`) no pasan por aquí: siguen como `yyyy-MM-dd`.
String instanteUtc(DateTime fecha) => fecha.toUtc().toIso8601String();
