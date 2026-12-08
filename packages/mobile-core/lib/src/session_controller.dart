import 'package:engenheiro_api/engenheiro_api.dart';
import 'package:engenheiro_auth/engenheiro_auth.dart';
import 'package:flutter/foundation.dart';

import 'chat_notifier.dart';

sealed class SessionState {
  const SessionState();
}

class SessionStarting extends SessionState {
  const SessionStarting();
}

class SessionSignedOut extends SessionState {
  const SessionSignedOut({this.message});
  final String? message;
}

class SessionSigningIn extends SessionState {
  const SessionSigningIn();
}

/// Token válido, mas a conta não tem vínculo ativo ou não está liberada para ESTE app.
class SessionNoAccess extends SessionState {
  const SessionNoAccess({this.requestId});
  final String? requestId;
}

class SessionFailed extends SessionState {
  const SessionFailed(this.error);
  final ApiException error;
}

class SessionReady extends SessionState {
  const SessionReady(this.me);
  final Me me;
}

/// Orquestra login, carga de capacidades e saída. O servidor continua autorizando cada chamada.
class SessionController extends ChangeNotifier {
  SessionController({required this.auth, required ApiClient Function(TokenProvider) apiFactory}) {
    api = apiFactory(_token);
  }

  final AuthSession auth;
  late final ApiClient api;
  SessionState _state = const SessionStarting();
  SessionState get state => _state;
  Me? get me => switch (_state) { SessionReady(:final me) => me, _ => null };

  /// "Entrar com Google" só aparece quando o IdP tem o Google configurado (consulta pública da API).
  bool googleAvailable = false;

  Future<String?> _token({bool forceRefresh = false}) async {
    final t = await auth.accessToken(forceRefresh: forceRefresh);
    if (t == null && _state is SessionReady) _set(const SessionSignedOut(message: 'Sua sessão terminou. Entre novamente.'));
    return t;
  }

  void _set(SessionState s) {
    if (s is SessionSignedOut && _state is! SessionSignedOut) _checkGoogle();
    _state = s;
    notifyListeners();
  }

  /// Só a tela de entrada precisa saber se há "Entrar com Google": consulta quando a sessão sai/não existe.
  void _checkGoogle() {
    api.googleLoginConfigured().then((v) {
      if (v == googleAvailable) return;
      googleAvailable = v;
      notifyListeners();
    });
  }

  Future<void> start() async {
    try {
      if (await auth.restore()) {
        await _loadMe();
      } else {
        _set(const SessionSignedOut());
      }
    } on AuthUnavailable {
      // Entrada salva, mas sem conexão agora: não pede senha de novo; "Tentar novamente" retoma.
      _set(SessionFailed(ApiException(status: 0, code: 'NETWORK_ERROR',
          detail: 'Sem conexão com o servidor. Sua entrada continua salva neste aparelho.')));
    } catch (_) {
      _set(const SessionSignedOut());
    }
  }

  /// "Tentar novamente" da tela de falha: recarrega o acesso, ou retoma a entrada salva se ainda não retomou.
  Future<void> retry() async {
    if (auth.isSignedIn) return _loadMe();
    _set(const SessionStarting());
    return start();
  }

  /// [google]: entra pelo Google (navegador do sistema, via IdP da empresa). Só funciona se a conta Google já
  /// estiver vinculada a um usuário interno; senão o IdP mostra "Convite necessário" e nada é criado.
  Future<void> signIn({bool google = false}) async {
    _set(const SessionSigningIn());
    try {
      await auth.login(idpHint: google ? 'google' : null);
    } on LoginCancelled {
      _set(SessionSignedOut(message: google
          ? 'Entrada pelo Google não concluída. Se apareceu "Convite necessário", entre com usuário e senha e vincule o Google em Minha conta.'
          : 'Entrada cancelada. Nada foi alterado.'));
      return;
    } catch (_) {
      _set(SessionSignedOut(message: google
          ? 'Não foi possível entrar com o Google. Tente de novo ou entre com usuário e senha.'
          : 'Não foi possível entrar. Verifique a conexão e tente de novo.'));
      return;
    }
    await _loadMe();
  }

  /// Minha conta: vincula a conta Google à pessoa já conectada e confirma na API (histórico). Devolve a mensagem.
  Future<({bool ok, String message})> linkGoogle() async {
    try {
      await auth.linkProvider('google');
      await api.confirmGoogleLink();
      return (ok: true, message: 'Conta Google vinculada. Agora você também pode entrar com ela.');
    } on LoginCancelled {
      return (ok: false, message: 'Vínculo cancelado. Nada foi alterado.');
    } on LinkFailed {
      return (ok: false, message: 'Não foi possível vincular. Se esta conta Google já estiver ligada a outro usuário, use outra.');
    } on ApiException catch (e) {
      return (ok: false, message: e.message);
    } catch (_) {
      return (ok: false, message: 'Não foi possível vincular agora. Verifique a conexão e tente de novo.');
    }
  }

  Future<void> reload() => _loadMe();

  /// Minha conta → segurança (ADR-039): troca de senha, verificação em 2 etapas ou e-mail, na tela do provedor.
  Future<({bool ok, String message})> accountAction(String kcAction, String what) async {
    try {
      await auth.runAction(kcAction);
      return (ok: true, message: '$what: concluído.');
    } on LoginCancelled {
      return (ok: false, message: '$what: cancelado; nada mudou.');
    } on LinkFailed {
      return (ok: false, message: '$what: não foi possível concluir. Tente de novo.');
    } catch (_) {
      return (ok: false, message: '$what: não foi possível abrir agora. Verifique a conexão.');
    }
  }

  /// Entrada recente (ADR-039): login de novo no navegador do sistema, sem sair do app; recarrega o acesso.
  Future<void> reauthenticate() async {
    try {
      await auth.login();
      await _loadMe();
    } on LoginCancelled {
      // A pessoa desistiu: continua na tela, a ação pedida não foi feita.
    }
  }

  Future<void> _loadMe() async {
    try {
      _set(SessionReady(await api.me()));
    } on ApiException catch (e) {
      if (e.isForbidden) {
        _set(SessionNoAccess(requestId: e.requestId));
      } else if (e.isUnauthenticated) {
        await auth.forget();
        _set(const SessionSignedOut(message: 'Sua sessão terminou. Entre novamente.'));
      } else {
        _set(SessionFailed(e));
      }
    }
  }

  Future<void> signOut() async {
    await auth.logout();
    await ChatNotifier.instance.release();
    _set(const SessionSignedOut());
  }
}
