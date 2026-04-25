class AppConfig {
  static const String baseUrl = 'https://erp-staging.fix.glass';
  static const String database = 'fixglass-staging-30048499';
  static const int testChannelId = 8747;

  static String get wsUrl => baseUrl.replaceFirst('https', 'wss').replaceFirst('http', 'ws');
}
