import 'package:engenheiro_api/engenheiro_api.dart';
import 'package:engenheiro_auth/engenheiro_auth.dart';
import 'package:engenheiro_design/engenheiro_design.dart';
import 'package:material_ui/material_ui.dart';
import 'app_config.dart';
import 'http_ambiente.dart';
import 'labels.dart';
import 'scope.dart';
import 'session_controller.dart';
import 'screens/chat_screens.dart' show ChatButton;

/// App completo a partir da configuração. [session] pode ser injetada em testes.
class EngenheiroApp extends StatefulWidget {
  const EngenheiroApp({super.key, required this.config, this.session});
  final AppConfig config;
  final SessionController? session;

  @override
  State<EngenheiroApp> createState() => _EngenheiroAppState();
}

class _EngenheiroAppState extends State<EngenheiroApp> {
  final _http = clienteHttpDoAmbiente();
  late final SessionController session = widget.session ??
      SessionController(
        auth: AuthSession(
          authenticator: AppAuthAuthenticator(AuthConfig(
            issuer: widget.config.issuer,
            clientId: widget.config.clientId,
            redirectScheme: widget.config.applicationId,
            allowInsecureConnections: widget.config.allowInsecure,
          )),
          store: OsSecureStore(),
        ),
        apiFactory: (tokens) =>
            ApiClient(baseUrl: widget.config.apiBaseUrl, tokenProvider: tokens, httpClient: _http),
      );

  @override
  void initState() {
    super.initState();
    if (widget.config.configurationError == null) session.start();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: widget.config.appName,
      debugShowCheckedModeBanner: false,
      theme: engTheme(),
      home: EngScope(
        config: widget.config,
        session: session,
        child: ListenableBuilder(
          listenable: session,
          builder: (context, _) {
            final err = widget.config.configurationError;
            if (err != null) return Scaffold(body: ErrorStateView(message: err));
            return switch (session.state) {
              SessionStarting() => const Scaffold(body: LoadingState(label: 'Verificando sessão')),
              SessionSignedOut(:final message) => EntryScreen(message: message),
              SessionSigningIn() => const EntryScreen(busy: true),
              SessionNoAccess(:final requestId) => NoAccessScreen(requestId: requestId),
              SessionFailed(:final error) => Scaffold(
                  body: ErrorStateView(message: error.message, requestId: error.requestId, offline: error.isNetwork, onRetry: session.retry)),
              SessionReady() => const AppShell(),
            };
          },
        ),
      ),
    );
  }
}

/// Entrada segura: conta individual, senha e segundo fator no provedor de identidade (navegador do sistema).
class EntryScreen extends StatelessWidget {
  const EntryScreen({super.key, this.message, this.busy = false});
  final String? message;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final s = EngScope.of(context);
    final t = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const EngBrand(height: 64),
                const SizedBox(height: 24),
                Text(s.config.appName, style: t.headlineSmall, textAlign: TextAlign.center),
                const SizedBox(height: 4),
                Text(engBrandLegalName, style: t.bodyMedium?.copyWith(color: EngColors.muted), textAlign: TextAlign.center),
                const SizedBox(height: 4),
                Text(s.config.audienceDescription, style: t.bodySmall?.copyWith(color: EngColors.muted), textAlign: TextAlign.center),
                const SizedBox(height: 32),
                if (message != null) ...[
                  Semantics(liveRegion: true, child: Text(message!, textAlign: TextAlign.center, style: const TextStyle(color: EngColors.warning))),
                  const SizedBox(height: 16),
                ],
                if (s.session.googleAvailable) ...[
                  OutlinedButton.icon(
                    key: const Key('entrar-google'),
                    style: OutlinedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: const Color(0xFF1F1F1F),
                        side: const BorderSide(color: Color(0xFF747775)), minimumSize: const Size.fromHeight(48)),
                    onPressed: busy ? null : () => s.session.signIn(google: true),
                    icon: const GoogleMark(),
                    label: const Text('Entrar com Google'),
                  ),
                  const SizedBox(height: 12),
                  Text('ou', style: t.bodySmall?.copyWith(color: EngColors.muted), textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                ],
                FilledButton.icon(
                  key: const Key('entrar-senha'),
                  onPressed: busy ? null : () => s.session.signIn(),
                  icon: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const EngIcon('shield', size: 20, color: EngColors.onPrimary),
                  label: Text(busy ? 'Abrindo login…' : 'Entrar com usuário e senha'),
                ),
                const SizedBox(height: 16),
                Text(
                    s.session.googleAvailable
                        ? 'Use a sua conta individual. O Google só entra numa conta já vinculada em Minha conta; quem libera o acesso é o patrão.'
                        : 'Use a sua conta individual. A senha e o segundo fator são confirmados pelo provedor de identidade da empresa.',
                    style: t.bodySmall?.copyWith(color: EngColors.muted), textAlign: TextAlign.center),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class NoAccessScreen extends StatelessWidget {
  const NoAccessScreen({super.key, this.requestId});
  final String? requestId;

  @override
  Widget build(BuildContext context) {
    final s = EngScope.of(context);
    return Scaffold(
      body: SafeArea(
        child: ForbiddenStateView(
          message: 'Esta conta não tem acesso ao ${s.config.appName}. Use o aplicativo do seu setor ou peça liberação ao administrador.'
              '${requestId == null ? '' : '\nCódigo: $requestId'}',
          action: OutlinedButton(onPressed: s.session.signOut, child: const Text('Sair desta conta')),
        ),
      ),
    );
  }
}

/// Navegação principal (máx. 5 destinos) filtrada por capacidade. Tablet usa trilho lateral.
class AppShell extends StatefulWidget {
  const AppShell({super.key});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final s = EngScope.of(context);
    final visible = [for (final d in s.config.destinations) ?d.resolve(s.me.can)];
    if (visible.isEmpty) {
      return Scaffold(
        body: SafeArea(
          child: ForbiddenStateView(
            message: 'Sua conta entrou, mas ainda não tem nenhuma função liberada neste aplicativo.',
            action: OutlinedButton(onPressed: s.session.signOut, child: const Text('Sair')),
          ),
        ),
      );
    }
    final index = _index.clamp(0, visible.length - 1);
    final current = visible[index];
    final wide = MediaQuery.sizeOf(context).width >= 840;
    final body = EngTabs(
      ids: [for (final d in visible) d.id],
      go: (id) {
        final i = visible.indexWhere((d) => d.id == id);
        if (i >= 0) setState(() => _index = i);
      },
      child: KeyedSubtree(key: ValueKey(current.id), child: Builder(builder: current.builder)),
    );

    final appBar = AppBar(
      toolbarHeight: 68,
      titleSpacing: 16,
      title: Row(children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(color: EngColors.green, borderRadius: BorderRadius.circular(11)),
          child: const Center(child: EngIcon('leaf', size: 21, color: EngColors.onPrimary)),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(engBrandShortName, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, letterSpacing: 1.1)),
            Text(s.me.branchName, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: EngColors.muted)),
          ]),
        ),
      ]),
      actions: [
        const ChatButton(), // ADR-051: chat interno patrão ↔ equipe, com não lidas
        IconButton(
          tooltip: 'Minha conta',
          icon: Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
                shape: BoxShape.circle, color: EngColors.surface, border: Border.all(color: EngColors.border)),
            child: Text(_initials(s.me.displayName),
                semanticsLabel: 'Minha conta', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          ),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => EngScope(config: s.config, session: s.session, child: const AccountScreen()))),
        ),
      ],
    );

    if (wide) {
      return Scaffold(
        appBar: appBar,
        body: Row(children: [
          NavigationRail(
            selectedIndex: index,
            labelType: NavigationRailLabelType.all,
            onDestinationSelected: (i) => setState(() => _index = i),
            destinations: [
              for (final d in visible)
                NavigationRailDestination(icon: EngIcon(d.icon), label: Text(d.navLabel)),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: EngReadableWidth(child: body)),
        ]),
      );
    }
    return Scaffold(
      appBar: appBar,
      body: EngReadableWidth(child: body),
      bottomNavigationBar: visible.length < 2
          ? null
          : NavigationBar(
              selectedIndex: index,
              onDestinationSelected: (i) => setState(() => _index = i),
              destinations: [for (final d in visible) NavigationDestination(icon: EngIcon(d.icon), label: d.navLabel)],
            ),
    );
  }
}

/// Duas letras do nome (ex.: "Ana Dias" → "AD"); sem nome, a primeira letra do que houver.
String _initials(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  if (parts.length == 1) return parts.first.substring(0, parts.first.length < 2 ? 1 : 2).toUpperCase();
  return (parts.first[0] + parts.last[0]).toUpperCase();
}

/// Conta: quem está conectado, em qual app/unidade, o que pode fazer, formas de entrada (senha, Google) e sessões
/// abertas (ADR-037). Sair encerra no app e no provedor.
class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key});
  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  LoginMethods? _methods;
  List<LoginSessionInfo>? _sessions;
  String? _methodsError;
  String? _sessionsError;
  ({bool ok, String message})? _notice;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_methods == null && _methodsError == null) _load();
  }

  Future<void> _load() async {
    final api = EngScope.of(context).session.api;
    try {
      final m = await api.loginMethods();
      if (mounted) {
        setState(() {
          _methods = m;
          _methodsError = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _methodsError = e.message);
    }
    try {
      final l = await api.loginSessions();
      if (mounted) {
        setState(() {
          _sessions = l;
          _sessionsError = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _sessionsError = e.code == 'INTEGRATION_UNAVAILABLE'
            ? 'Provedor de identidade NÃO CONFIGURADO ou fora do ar: sessões indisponíveis.'
            : e.message);
      }
    }
  }

  Future<void> _run(Future<({bool ok, String message})> Function() fn) async {
    setState(() => _busy = true);
    final r = await fn();
    if (!mounted) return;
    setState(() {
      _notice = r;
      _busy = false;
    });
    await _load();
  }

  Future<({bool ok, String message})> _try(Future<void> Function() fn, String ok) async {
    try {
      await fn();
      return (ok: true, message: ok);
    } on ApiException catch (e) {
      return (ok: false, message: e.message);
    }
  }

  Future<bool> _confirm(String title, String body) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(title: Text(title), content: Text(body), actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Confirmar')),
        ]),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final s = EngScope.of(context);
    final me = s.me;
    final t = Theme.of(context).textTheme;
    final m = _methods;
    return Scaffold(
      appBar: AppBar(title: const Text('Minha conta')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(me.displayName, style: t.titleLarge),
                const SizedBox(height: 4),
                Text('${labelOf(templateLabels, me.roleTemplate)} · ${labelOf(sectorLabels, me.sector)}', style: const TextStyle(color: EngColors.muted)),
                Text('${me.organizationName} · ${me.branchName}', style: const TextStyle(color: EngColors.muted)),
                Text(labelOf(clientLabels, me.clientId), style: const TextStyle(color: EngColors.muted)),
              ]),
            ),
          ),
          const SizedBox(height: 16),
          Text('O que você pode fazer neste app', style: t.titleMedium),
          const SizedBox(height: 8),
          Text(me.admin ? 'Acesso de administrador.' : '${me.capabilities.length} permissões liberadas pelo administrador.',
              style: const TextStyle(color: EngColors.muted)),
          if (_notice != null) ...[
            const SizedBox(height: 16),
            Semantics(
              liveRegion: true,
              child: Text(_notice!.message, style: TextStyle(color: _notice!.ok ? EngColors.green : EngColors.warning)),
            ),
          ],
          const SizedBox(height: 24),
          Text('Formas de entrada', style: t.titleMedium),
          const SizedBox(height: 8),
          if (m == null && _methodsError == null) const LinearProgressIndicator(),
          if (_methodsError != null) Text(_methodsError!, style: const TextStyle(color: EngColors.warning)),
          if (m != null && !m.configured)
            const Text('Provedor de identidade NÃO CONFIGURADO neste servidor: só usuário e senha.', style: TextStyle(color: EngColors.muted)),
          if (m != null && m.configured) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const EngIcon('lock'),
              title: const Text('Usuário e senha'),
              subtitle: Text(m.password ? 'Ativa' : 'Sem senha cadastrada'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const GoogleMark(size: 22),
              title: const Text('Google'),
              subtitle: Text(!m.googleConfigured
                  ? 'NÃO CONFIGURADO pela empresa'
                  : m.googleLinked
                      ? 'Vinculada${m.googleEmail == null ? '' : ' · ${m.googleEmail}'}'
                      : 'Não vinculada. Depois de vincular, você entra com o Google e mantém as mesmas permissões.'),
            ),
            if (m.googleConfigured && !m.googleLinked)
              OutlinedButton.icon(
                key: const Key('vincular-google'),
                onPressed: _busy ? null : () => _run(s.session.linkGoogle),
                icon: const GoogleMark(),
                label: const Text('Vincular conta Google'),
              ),
            if (m.googleConfigured && m.googleLinked)
              OutlinedButton(
                key: const Key('desvincular-google'),
                onPressed: _busy || !m.password
                    ? null
                    : () async {
                        if (!await _confirm('Desvincular conta Google?', 'Você continuará entrando com usuário e senha.')) return;
                        await _run(() => _try(s.session.api.unlinkGoogle, 'Conta Google desvinculada.'));
                      },
                child: Text(m.password ? 'Desvincular' : 'Desvincular (cadastre uma senha antes)'),
              ),
          ],
          const SizedBox(height: 24),
          Text('Segurança', style: t.titleMedium),
          const Text('Na tela de login da empresa: o app nunca vê sua senha.', style: TextStyle(color: EngColors.muted, fontSize: 12)),
          Wrap(spacing: 8, children: [
            OutlinedButton(key: const Key('trocar-senha'), onPressed: _busy ? null : () => _run(() => s.session.accountAction('UPDATE_PASSWORD', 'Senha')),
                child: const Text('Trocar senha')),
            OutlinedButton(onPressed: _busy ? null : () => _run(() => s.session.accountAction('CONFIGURE_TOTP', 'Verificação em 2 etapas')),
                child: const Text('Verificação em 2 etapas')),
            OutlinedButton(onPressed: _busy ? null : () => _run(() => s.session.accountAction('UPDATE_EMAIL', 'E-mail')),
                child: const Text('Trocar e-mail')),
            TextButton(onPressed: _busy ? null : () async {
              final c = TextEditingController(text: me.displayName);
              final name = await showDialog<String>(context: context, builder: (d) => AlertDialog(
                title: const Text('Seu nome'),
                content: TextField(controller: c, maxLength: 160, autofocus: true),
                actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Voltar')),
                  FilledButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('Salvar'))],
              ));
              if (name == null || name.isEmpty || !mounted) return;
              await _run(() => _try(() async {
                await s.session.api.updateDisplayName(name);
                await s.session.reload();
              }, 'Nome atualizado.'));
            }, child: const Text('Editar nome')),
          ]),
          const SizedBox(height: 24),
          Text('Sessões e dispositivos', style: t.titleMedium),
          const SizedBox(height: 8),
          if (_sessions == null && _sessionsError == null) const LinearProgressIndicator(),
          if (_sessionsError != null) Text(_sessionsError!, style: const TextStyle(color: EngColors.muted)),
          for (final x in _sessions ?? const <LoginSessionInfo>[])
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(x.clients.isEmpty ? 'Login' : x.clients.map((c) => labelOf(clientLabels, c)).join(', ')),
              subtitle: Text([
                if (x.current) 'Esta sessão',
                if (x.method != null) 'Entrou com ${x.method == 'GOOGLE' ? 'Google' : 'usuário e senha'}',
                'último uso ${_fmt(x.lastAccessAt)}',
                if (x.ipAddress != null && x.ipAddress!.isNotEmpty) 'IP ${x.ipAddress}',
              ].join(' · ')),
              trailing: x.current
                  ? null
                  : TextButton(
                      onPressed: _busy ? null : () => _run(() => _try(() => s.session.api.endLoginSession(x.id), 'Sessão encerrada.')),
                      child: const Text('Encerrar'),
                    ),
            ),
          if (_sessions != null && _sessions!.length > 1)
            TextButton(
              onPressed: _busy ? null : () => _run(() => _try(s.session.api.endOtherLoginSessions, 'As outras sessões foram encerradas.')),
              child: const Text('Encerrar as outras'),
            ),
          if (_sessions != null && _sessions!.isNotEmpty)
            TextButton(
              onPressed: _busy
                  ? null
                  : () async {
                      final nav = Navigator.of(context);
                      final session = s.session;
                      if (!await _confirm('Encerrar todas as sessões?', 'Inclui esta. Você precisará entrar de novo em todos os aparelhos.')) return;
                      setState(() => _busy = true);
                      try {
                        await session.api.endAllLoginSessions();
                      } on ApiException catch (_) {}
                      nav.pop();
                      await session.signOut();
                    },
              child: const Text('Encerrar todas'),
            ),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            onPressed: () async {
              Navigator.of(context).pop();
              await s.session.signOut();
            },
            icon: const EngIcon('close', size: 18),
            label: const Text('Sair'),
          ),
        ]),
      ),
    );
  }

  static String _fmt(DateTime d) {
    final l = d.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(l.day)}/${two(l.month)} ${two(l.hour)}:${two(l.minute)}';
  }
}

/// Troca de aba de dentro de uma tela (ex.: "Ver relatórios" no Início abre a aba Relatórios, sem empilhar outra cópia).
/// Só conhece as abas que a pessoa vê; fora do app com abas (testes, telas empilhadas) [maybeOf] é nulo.
class EngTabs extends InheritedWidget {
  const EngTabs({super.key, required this.ids, required this.go, required super.child});
  final List<String> ids;
  final void Function(String id) go;

  static EngTabs? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<EngTabs>();

  /// Abre a aba `id` se ela existir para esta pessoa; devolve se abriu.
  static bool open(BuildContext context, String id) {
    final t = maybeOf(context);
    if (t == null || !t.ids.contains(id)) return false;
    t.go(id);
    return true;
  }

  @override
  bool updateShouldNotify(EngTabs old) => old.ids.join() != ids.join();
}
