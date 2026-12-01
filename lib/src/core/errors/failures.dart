import 'package:equatable/equatable.dart';

/// Clase base inmutable para todos los fallos del dominio en PorciTech.
/// Usada en combinación con `fpdart` en retornos `Either<Failure, T>`.
abstract class Failure extends Equatable {
  final String message;
  final int? statusCode;

  /// `codigo` del backend cuando el fallo viene de un error HTTP (V9).
  final String? codigo;

  const Failure(this.message, [this.statusCode, this.codigo]);

  @override
  List<Object?> get props => [message, statusCode, codigo];
}

/// Fallo por error de validación o solicitud incorrecta (HTTP 400).
class ValidationFailure extends Failure {
  const ValidationFailure(super.message, [super.statusCode = 400, super.codigo]);
}

/// Fallo por falta de credenciales o sesión expirada (HTTP 401).
class AuthFailure extends Failure {
  const AuthFailure([super.message = 'Sesión no autorizada o token expirado.', super.statusCode = 401]);
}

/// Fallo por permisos insuficientes del operario/usuario (HTTP 403).
class ForbiddenFailure extends Failure {
  const ForbiddenFailure([super.message = 'Acceso denegado: permisos insuficientes.', super.statusCode = 403]);
}

/// Fallo por recurso no encontrado en el servidor (HTTP 404).
class NotFoundFailure extends Failure {
  const NotFoundFailure([super.message = 'El registro o animal solicitado no fue encontrado.', super.statusCode = 404, super.codigo]);
}

/// Fallo de servidor interno en FastAPI (HTTP 500).
class ServerFailure extends Failure {
  const ServerFailure([super.message = 'Error interno en el servidor de PorciTech.', super.statusCode = 500, super.codigo]);
}

/// D1: el servidor no respondió a tiempo y el resultado es desconocido. La UI
/// ofrece "Reintentar" con el mismo [idLocal] (idempotente en el backend).
class RespuestaPendienteFailure extends Failure {
  final String idLocal;

  const RespuestaPendienteFailure(super.message, this.idLocal);

  @override
  List<Object?> get props => [...super.props, idLocal];
}

/// Fallo por falta de conectividad a Internet o red en galpón.
class NetworkFailure extends Failure {
  const NetworkFailure([super.message = 'Sin conexión a la red de granja. Operando en modo local.']);
}

/// Fallo en almacenamiento local seguro o caché en disco.
class StorageFailure extends Failure {
  const StorageFailure(super.message);
}

/// Fallo por violación de reglas zootécnicas (p. ej., registrar parto en macho).
class ZootechnicalFailure extends Failure {
  const ZootechnicalFailure(super.message);
}

/// Fallo inesperado general.
class UnexpectedFailure extends Failure {
  const UnexpectedFailure([super.message = 'Ocurrió un error inesperado.']);
}
