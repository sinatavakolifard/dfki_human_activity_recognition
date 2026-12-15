import 'package:flutter_test/flutter_test.dart';
import 'package:har_app/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('backend endpoint comes from the build, not from preferences',
      () async {
    SharedPreferences.setMockInitialValues({
      'backend_base_url': 'https://typed-by-user.example',
      'backend_api_key': 'typed-key',
      'backend_upload_opt_in': true,
    });
    final storage = await StorageService.create(
      endpoint: const BackendEndpoint(
        baseUrl: 'https://built-in.example',
        apiKey: 'built-in-key',
      ),
    );

    final config = storage.backendConfig;
    expect(config.baseUrl, 'https://built-in.example');
    expect(config.apiKey, 'built-in-key');
    expect(config.isReadyForUpload, isTrue);

    // The old user-typed values are removed from disk.
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('backend_base_url'), isFalse);
    expect(prefs.containsKey('backend_api_key'), isFalse);
    expect(prefs.getBool('backend_upload_opt_in'), isTrue);
  });

  test('a build without an endpoint cannot upload', () async {
    SharedPreferences.setMockInitialValues({'backend_upload_opt_in': true});
    final storage = await StorageService.create(
      endpoint: const BackendEndpoint(baseUrl: '', apiKey: ''),
    );
    expect(storage.backendConfig.isConfigured, isFalse);
    expect(storage.backendConfig.isReadyForUpload, isFalse);
  });

  test('privacy policy URL is derived from the backend URL', () {
    expect(
      const BackendEndpoint(baseUrl: 'https://h.example/', apiKey: 'k')
          .privacyPolicyUrl
          .toString(),
      'https://h.example/privacy',
    );
    expect(
      const BackendEndpoint(baseUrl: 'https://h.example', apiKey: 'k')
          .privacyPolicyUrl
          .toString(),
      'https://h.example/privacy',
    );
    expect(
      const BackendEndpoint(baseUrl: '', apiKey: '').privacyPolicyUrl,
      isNull,
    );
  });
}
