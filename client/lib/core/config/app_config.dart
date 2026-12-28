class AppConfig {
  static const String appVersion = String.fromEnvironment(
    'CADENCE_APP_VERSION',
    defaultValue: '0.5.0',
  );
  static String get displayVersion =>
      appVersion.startsWith('v') ? appVersion : 'v$appVersion';
  static const String githubReleasesLatestApiUrl =
      'https://api.github.com/repos/niancapy/Cadence/releases/latest';
  static const String githubReleasesPageUrl =
      'https://github.com/niancapy/Cadence/releases/latest';

  /// Optional compile-time relay server URL.
  /// Note: Solo mode works completely offline even if this server is unreachable!
  static const String defaultServerUrl = String.fromEnvironment(
    'CADENCE_SERVER_URL',
    defaultValue: 'http://127.0.0.1:8080',
  );

  static String normalizeServerBaseUrl(String url) =>
      url.trim().replaceFirst(RegExp(r'/+$'), '');

  static String toWebSocketUrl({
    required String httpBaseUrl,
    required String spaceId,
    required String deviceId,
    required String token,
  }) {
    final uri = Uri.parse('${normalizeServerBaseUrl(httpBaseUrl)}/ws');
    final wsScheme = uri.scheme == 'https' ? 'wss' : 'ws';
    return uri.replace(
      scheme: wsScheme,
      queryParameters: {
        'space_id': spaceId,
        'device_id': deviceId,
        'token': token,
      },
    ).toString();
  }
}
