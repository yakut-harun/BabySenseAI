import '../../core/config/app_config.dart';
import '../../domain/entities/app_models.dart';
import '../../domain/repositories/app_repositories.dart';
import '../../services/backend_auth_service.dart';
import 'local_repositories.dart';
import '../local/local_store.dart';

/// Uses Keycloak when backend auth is enabled, otherwise local demo auth.
final class HybridAuthRepository implements AuthRepository {
  HybridAuthRepository({
    required LocalAppStore store,
    BackendAuthService? backendAuth,
  })  : _store = store,
        _local = LocalAuthRepository(store),
        _backend = backendAuth ?? BackendAuthService();

  final LocalAppStore _store;
  final LocalAuthRepository _local;
  final BackendAuthService _backend;

  @override
  Future<bool> get isBackendAuthEnabled async =>
      AppConfig.useBackendAuth && await _backend.isBackendReachable();

  @override
  Future<AppUser?> currentUser() async {
    if (AppConfig.useBackendAuth) {
      final backendUser = await _backend.currentUser();
      if (backendUser != null) return backendUser;
    }
    return _local.currentUser();
  }

  @override
  Future<AppUser> signIn(String email, String password) async {
    return _local.signIn(email, password);
  }

  @override
  Future<AppUser> signInWithKeycloak() async {
    final user = await _backend.signInWithKeycloak();
    await _store.saveUser(user);
    return user;
  }

  @override
  Future<AppUser> register(String name, String email, String password) async {
    return _local.register(name, email, password);
  }

  @override
  Future<void> signOut() async {
    await _backend.signOut();
    await _local.signOut();
  }
}
