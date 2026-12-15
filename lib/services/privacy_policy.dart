import 'package:url_launcher/url_launcher.dart';

import 'storage_service.dart';

/// Opens the privacy policy in the browser. Returns false if this build has
/// no backend (so no policy URL) or no app could open the link.
Future<bool> openPrivacyPolicy(BackendEndpoint endpoint) async {
  final url = endpoint.privacyPolicyUrl;
  if (url == null) return false;
  try {
    return await launchUrl(url, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}
