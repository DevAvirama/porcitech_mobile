/// Texto corto de un UUID para descripciones visibles (p. ej. en la cola
/// offline). Solo es una ayuda visual: nunca se usa como identidad (D8).
String etiquetaCorta(String id) =>
    id.length > 8 ? id.substring(0, 8) : (id.isEmpty ? '—' : id);
