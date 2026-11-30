/// Excepción base del ecosistema PorciTech para la capa de datos e infraestructura.
abstract class AppException implements Exception {
  final String message;
  final int? statusCode;

  /// `codigo` estable del cuerpo de error del backend (`ErrorConCodigo`), p. ej.
  /// `vista_no_cenital`, `peso_fuera_de_rango` o `pesaje_anulado` (V9).
  final String? codigo;

  const AppException(this.message, [this.statusCode, this.codigo]);

  @override
  String toString() => 'AppException: $message (código: $statusCode)';
}

/// Solicitud malformada o validación fallida (HTTP 400).
class BadRequestException extends AppException {
  const BadRequestException(super.message, [super.statusCode = 400, super.codigo]);
}

/// Token ausente, inválido o expirado (HTTP 401).
class UnauthorizedException extends AppException {
  const UnauthorizedException([super.message = 'No autorizado.', super.statusCode = 401, super.codigo]);
}

/// Usuario sin rol adecuado (HTTP 403).
class ForbiddenException extends AppException {
  const ForbiddenException([super.message = 'Acceso denegado.', super.statusCode = 403, super.codigo]);
}

/// Recurso inexistente (HTTP 404).
class NotFoundException extends AppException {
  const NotFoundException([super.message = 'Recurso no encontrado.', super.statusCode = 404, super.codigo]);
}

/// Error interno del backend FastAPI (HTTP 500).
class ServerException extends AppException {
  const ServerException([super.message = 'Error en el servidor de PorciTech.', super.statusCode = 500, super.codigo]);
}

/// Ausencia de red física o timeout de conexión en corral.
class NoInternetException extends AppException {
  const NoInternetException([super.message = 'Sin conexión a internet.']);
}

/// Error al leer o escribir en Secure Storage o SharedPreferences.
class CacheException extends AppException {
  const CacheException(super.message);
}
