import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porcitech_mobile/src/core/constants/api_constants.dart';
import 'package:porcitech_mobile/src/core/di/core_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// S9 (M-15): HTTP en claro solo en debug; HTTPS de producción en release.
void main() {
  group('ApiConstants', () {
    test('la URL de producción es HTTPS', () {
      expect(ApiConstants.productionBaseUrl, 'https://api.porcitech.me/api/v1');
    });

    test('el HTTP en claro solo se permite en builds debug', () {
      expect(ApiConstants.permiteHttpEnClaro, ApiConstants.esBuildDebug);
    });

    test('la URL por defecto depende del tipo de build (sin API_BASE_URL)', () {
      expect(
        ApiConstants.defaultBaseUrl,
        ApiConstants.esBuildDebug
            ? ApiConstants.devLanBaseUrl
            : ApiConstants.productionBaseUrl,
      );
    }, skip: const String.fromEnvironment('API_BASE_URL').isNotEmpty);
  });

  group('normalizeServerInput con HTTP permitido (debug)', () {
    String n(String raw) =>
        ApiBaseUrlNotifier.normalizeServerInput(raw, permitirHttp: true);

    test('IP sin esquema → http con puerto 8000', () {
      expect(n('192.168.1.7'), 'http://192.168.1.7:8000/api/v1');
      expect(n('192.168.1.7:9000/'), 'http://192.168.1.7:9000/api/v1');
    });

    test('https explícito se respeta', () {
      expect(n('https://api.porcitech.me'), 'https://api.porcitech.me/api/v1');
    });
  });

  group('normalizeServerInput sin HTTP en claro (release/profile)', () {
    String n(String raw) =>
        ApiBaseUrlNotifier.normalizeServerInput(raw, permitirHttp: false);

    test('dominio sin esquema → https sin forzar el puerto 8000', () {
      expect(n('api.porcitech.me'), 'https://api.porcitech.me/api/v1');
      expect(n('https://api.porcitech.me/api/v1/'),
          'https://api.porcitech.me/api/v1');
    });

    test('http:// explícito se rechaza', () {
      expect(() => n('http://192.168.1.7:8000'), throwsFormatException);
    });

    test('vacío → URL por defecto', () {
      expect(n('   '), ApiConstants.defaultBaseUrl);
    });
  });

  group('etiquetaServidor', () {
    test('https sin puerto muestra solo el host', () {
      expect(ApiBaseUrlNotifier.etiquetaServidor('https://api.porcitech.me/api/v1'),
          'api.porcitech.me');
    });

    test('http muestra host:puerto', () {
      expect(
          ApiBaseUrlNotifier.etiquetaServidor('http://192.168.1.7:8000/api/v1'),
          '192.168.1.7:8000');
    });
  });

  group('ApiBaseUrlNotifier', () {
    test('usa la URL guardada si es válida para el build actual', () async {
      SharedPreferences.setMockInitialValues({
        'porcitech_custom_api_base_url': 'https://otra.porcitech.me/api/v1',
      });
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
      ]);
      addTearDown(container.dispose);

      expect(container.read(apiBaseUrlProvider),
          'https://otra.porcitech.me/api/v1');
    });
  });
}
