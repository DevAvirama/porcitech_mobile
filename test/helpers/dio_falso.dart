import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:porcitech_mobile/src/core/network/dio_client.dart';
import 'package:porcitech_mobile/src/core/network/network_info.dart';
import 'package:porcitech_mobile/src/core/storage/secure_storage_service.dart';

/// Adaptador HTTP falso: guarda cada petición y responde con [responder].
class AdaptadorFalso implements HttpClientAdapter {
  final List<RequestOptions> peticiones = [];
  Future<ResponseBody> Function(RequestOptions options) responder;

  AdaptadorFalso(this.responder);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    peticiones.add(options);
    return responder(options);
  }

  @override
  void close({bool force = false}) {}
}

/// Respuesta JSON con [status].
ResponseBody respuestaJson(int status, Object body) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

class _SiempreConectado implements NetworkInfo {
  @override
  Future<bool> get isConnected async => true;

  @override
  Stream<bool> get onConnectivityChanged => const Stream.empty();
}

/// [DioClient] real (interceptor y mapeo de errores incluidos) sobre [adaptador].
DioClient clienteFalso(AdaptadorFalso adaptador) {
  FlutterSecureStorage.setMockInitialValues({});
  final dio = Dio(BaseOptions(baseUrl: 'http://api.test/api/v1'))
    ..httpClientAdapter = adaptador;
  return DioClient(
    dio: dio,
    secureStorage: SecureStorageService(storage: const FlutterSecureStorage()),
    networkInfo: _SiempreConectado(),
  );
}

/// Campos de texto de un `multipart/form-data`.
Map<String, String> camposFormulario(RequestOptions options) {
  final data = options.data;
  if (data is! FormData) return const {};
  return {for (final f in data.fields) f.key: f.value};
}
