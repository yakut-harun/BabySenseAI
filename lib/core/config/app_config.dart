/// Runtime configuration for API and Keycloak integration.
abstract final class AppConfig {
  static const apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://10.0.2.2:8000',
  );

  static const keycloakIssuer = String.fromEnvironment(
    'KEYCLOAK_ISSUER',
    defaultValue: 'http://10.0.2.2:8080/realms/babysense',
  );

  static const keycloakClientId = 'babysense-mobile';
  static const oauthRedirectUri = 'babysense://oauth/callback';

  static const useBackendAuth = bool.fromEnvironment(
    'USE_BACKEND_AUTH',
    defaultValue: false,
  );

  static String get authMePath => '$apiBaseUrl/v1/auth/me';
  static String get healthPath => '$apiBaseUrl/health';
  static String get oauthConfigPath =>
      '$apiBaseUrl/v1/auth/oauth-configuration';

  static String get authorizationEndpoint =>
      '$keycloakIssuer/protocol/openid-connect/auth';

  static String get tokenEndpoint =>
      '$keycloakIssuer/protocol/openid-connect/token';
}
