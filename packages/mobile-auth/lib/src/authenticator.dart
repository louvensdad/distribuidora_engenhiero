import 'package:flutter/services.dart';
import 'package:flutter_appauth/flutter_appauth.dart';
import 'auth_config.dart';

class TokenSet {
  const TokenSet({required this.accessToken, required this.expiresAt, this.refreshToken, this.idToken});
  final String accessToken;
  final DateTime expiresAt;
  final String? refreshToken;
  final String? idToken;

  bool expiresWithin(Duration margin, DateTime now) => !expiresAt.isAfter(now.add(margin));
}

/// Login cancelado pelo usuário (fechou o navegador) — não é erro.
class LoginCancelled implements Exception {}

/// Provedor recusou o refresh (conta bloqueada, sessão revogada no IdP...).
class RefreshRejected implements Exception {}

/// Não deu para falar com o provedor (sem internet, servidor fora): a entrada salva continua valendo.
class AuthUnavailable implements Exception {}

/// O IdP recusou a ação (ex.: conta Google já vinculada a outro usuário). A sessão continua válida.
class LinkFailed implements Exception {}

abstract interface class Authenticator {
  /// [idpHint] "google": vai direto ao Google pelo IdP da empresa; a conta só entra se já estiver vinculada.
  Future<TokenSet> login({String? idpHint});

  /// Vincula a conta [provider] ao usuário JÁ autenticado (ação idp_link do IdP, no navegador do sistema).
  Future<TokenSet> linkProvider(String provider);

  /// Ação de segurança do próprio provedor (UPDATE_PASSWORD, CONFIGURE_TOTP, UPDATE_EMAIL), já autenticado.
  Future<TokenSet> runAction(String kcAction);
  Future<TokenSet> refresh(String refreshToken);
  Future<void> endSession(String? idToken);
}

/// Resposta OAuth do provedor ao refresh (AppAuth: tipo 2 = erro do endpoint de token), e não falha de transporte.
bool refreshRejectedByProvider(String? type, String? error) => type == '2' || (error != null && error.isNotEmpty);

/// Implementação AppAuth: Custom Tabs no Android, ASWebAuthenticationSession no iOS. PKCE S256 automático.
class AppAuthAuthenticator implements Authenticator {
  AppAuthAuthenticator(this.config, {FlutterAppAuth? appAuth}) : _appAuth = appAuth ?? const FlutterAppAuth();
  final AuthConfig config;
  final FlutterAppAuth _appAuth;

  @override
  Future<TokenSet> login({String? idpHint}) => _authorize(
        prompt: const ['login'],
        extra: {'kc_idp_hint': ?idpHint},
      );

  @override
  Future<TokenSet> linkProvider(String provider) => runAction('idp_link:$provider');

  @override
  Future<TokenSet> runAction(String kcAction) async {
    // Sem prompt=login: reaproveita a sessão do navegador; se ela venceu, o IdP pede usuário e senha antes.
    final (tokens, extra) = await _authorizeWithExtra(prompt: null, extra: {'kc_action': kcAction});
    final status = extra?['kc_action_status']?.toString();
    if (status == 'cancelled') throw LoginCancelled();
    if (status != null && status != 'success') throw LinkFailed();
    return tokens;
  }

  Future<TokenSet> _authorize({List<String>? prompt, Map<String, String> extra = const {}}) async =>
      (await _authorizeWithExtra(prompt: prompt, extra: extra)).$1;

  /// Authorization Code + PKCE S256, state e nonce (AppAuth) no navegador do sistema; nenhuma senha passa pelo app.
  Future<(TokenSet, Map<String, dynamic>?)> _authorizeWithExtra({List<String>? prompt, Map<String, String> extra = const {}}) async {
    try {
      final r = await _appAuth.authorizeAndExchangeCode(AuthorizationTokenRequest(
        config.clientId,
        config.redirectUrl,
        issuer: config.issuer,
        scopes: config.scopes,
        allowInsecureConnections: config.allowInsecureConnections,
        promptValues: prompt,
        additionalParameters: extra.isEmpty ? null : extra,
      ));
      return (_toSet(r.accessToken, r.accessTokenExpirationDateTime, r.refreshToken, r.idToken), r.authorizationAdditionalParameters);
    } on PlatformException catch (e) {
      if (e.code.contains('authorize_and_exchange_code_failed') && (e.message ?? '').contains('User cancelled')) {
        throw LoginCancelled();
      }
      if ((e.details?.toString() ?? '').contains('user_did_cancel') || (e.message ?? '').toLowerCase().contains('cancel')) {
        throw LoginCancelled();
      }
      rethrow;
    }
  }

  @override
  Future<TokenSet> refresh(String refreshToken) async {
    try {
      final r = await _appAuth.token(TokenRequest(
        config.clientId,
        config.redirectUrl,
        issuer: config.issuer,
        refreshToken: refreshToken,
        scopes: config.scopes,
        allowInsecureConnections: config.allowInsecureConnections,
      ));
      return _toSet(r.accessToken, r.accessTokenExpirationDateTime, r.refreshToken ?? refreshToken, r.idToken);
    } on FlutterAppAuthPlatformException catch (e) {
      // Só a resposta do provedor (invalid_grant: sessão encerrada, conta bloqueada) apaga a entrada salva.
      // Falha de rede não: sem internet o app não pode "esquecer" a pessoa e pedir senha de novo.
      throw refreshRejectedByProvider(e.platformErrorDetails.type, e.platformErrorDetails.error)
          ? RefreshRejected()
          : AuthUnavailable();
    } on PlatformException {
      throw AuthUnavailable();
    }
  }

  @override
  Future<void> endSession(String? idToken) async {
    await _appAuth.endSession(EndSessionRequest(
      idTokenHint: idToken,
      postLogoutRedirectUrl: config.postLogoutRedirectUrl,
      issuer: config.issuer,
      allowInsecureConnections: config.allowInsecureConnections,
    ));
  }

  TokenSet _toSet(String? access, DateTime? exp, String? refresh, String? id) {
    if (access == null) throw StateError('Provedor não devolveu access token');
    return TokenSet(accessToken: access, expiresAt: exp ?? DateTime.now().add(const Duration(minutes: 5)),
        refreshToken: refresh, idToken: id);
  }
}
