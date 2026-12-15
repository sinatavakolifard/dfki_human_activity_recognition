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

  test('each install gets one stable device secret; Delete all renews it',
      () async {
    SharedPreferences.setMockInitialValues({});
    const endpoint = BackendEndpoint(baseUrl: 'https://h', apiKey: 'k');
    final storage = await StorageService.create(endpoint: endpoint);
    final secret = storage.deviceSecret;
    // 32 random bytes, base64url without padding.
    expect(secret, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
    expect(storage.backendConfig.deviceSecret, secret);

    // Survives a restart.
    final again = await StorageService.create(endpoint: endpoint);
    expect(again.deviceSecret, secret);

    // "Delete all" wipes it; the next profile comes with a new one.
    await again.wipeAll();
    expect(again.deviceSecret, isEmpty);
    await again.ensureUserProfile();
    expect(again.deviceSecret, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
    expect(again.deviceSecret, isNot(secret));
  });

  test('uploads are on by default, and turning them off sticks', () async {
    SharedPreferences.setMockInitialValues({});
    const endpoint = BackendEndpoint(baseUrl: 'https://h', apiKey: 'k');
    final storage = await StorageService.create(endpoint: endpoint);
    expect(storage.backendConfig.uploadOptIn, isTrue);
    expect(storage.backendConfig.isReadyForUpload, isTrue);

    await storage.setUploadOptIn(false);
    final again = await StorageService.create(endpoint: endpoint);
    expect(again.backendConfig.uploadOptIn, isFalse);
    expect(again.backendConfig.isReadyForUpload, isFalse);
  });
}
