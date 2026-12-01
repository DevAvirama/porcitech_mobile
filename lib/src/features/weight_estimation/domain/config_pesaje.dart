/// V11-MOV / D3: espejo en el móvil de la flag `MOVIL_PESAJE_IA_PERSISTIR` del
/// backend (Decisión C de la Ola 4).
///
/// Apagada (por defecto) = **modo recolección**: el peso que se guarda es el
/// de la báscula, escrito por el operario y enviado a `/pesajes/manual`; la
/// foto va a `/pesajes/vision` con `persistir=false` y su estimación es solo
/// de referencia: nunca se copia al registro. Se mantiene así hasta CV13
/// (evidencia + `id_pesaje_bascula`). Encendida, la foto se guarda por
/// `/vision` con `persistir=true` e `id_local`, nunca por `/manual`.
abstract final class ConfigPesaje {
  static const bool pesajeIaPersistir =
      bool.fromEnvironment('MOVIL_PESAJE_IA_PERSISTIR');

  static bool get modoRecoleccion => !pesajeIaPersistir;
}
