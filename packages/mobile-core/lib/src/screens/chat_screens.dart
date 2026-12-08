import 'dart:async';

import 'package:engenheiro_api/engenheiro_api.dart';
import 'package:engenheiro_design/engenheiro_design.dart';
import 'package:material_ui/material_ui.dart';

import '../chat_notifier.dart';
import '../live_changes.dart';
import '../scope.dart';

/// Chat interno (ADR-051): patrão ↔ balconista, entregador e contador. O servidor decide quem fala com quem; o app só
/// mostra. Mensagem "pedido" pede "Recebi" de quem recebe. A marca de mudanças (3 s) atualiza tudo sozinha.
typedef J = Map<String, dynamic>;

String _hm(String? iso) {
  if (iso == null) return '';
  final t = DateTime.tryParse(iso)?.toUtc().subtract(const Duration(hours: 3));
  if (t == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(t.day)}/${two(t.month)} ${two(t.hour)}:${two(t.minute)}';
}

/// Botão da barra de cima com o número de mensagens não lidas e pedidos a confirmar.
class ChatButton extends StatefulWidget {
  const ChatButton({super.key});
  @override
  State<ChatButton> createState() => _ChatButtonState();
}

class _ChatButtonState extends State<ChatButton> {
  int _count = 0;
  int? _unread; // null = ainda não carregou (o primeiro número não toca som)
  VoidCallback? _unsubscribe;
  Timer? _background;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_unsubscribe == null) {
      final api = EngScope.of(context).api;
      _unsubscribe = LiveChanges.of(api).subscribe(_load);
      // ADR-052: também confere em segundo plano (a marca de mudanças só roda com o app na tela).
      _background = Timer.periodic(const Duration(seconds: 15), (_) => _load());
      ChatNotifier.instance.keepAlive();
      _load();
    }
  }

  @override
  void dispose() {
    _unsubscribe?.call();
    _background?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final api = EngScope.of(context).api;
    try {
      final s = await api.getJson('/api/v1/chat/summary');
      final unread = ((s['unread'] as num?) ?? 0).toInt();
      final n = unread + ((s['pending_acks'] as num?) ?? 0).toInt();
      final before = _unread;
      _unread = unread;
      if (before != null && unread > before) await _ring(api);
      if (mounted && n != _count) setState(() => _count = n);
    } on ApiException {
      // Sem rede: mantém o número anterior; o chat continua acessível.
    }
  }

  /// Mensagem nova: notificação com som dizendo quem mandou e o começo do texto.
  Future<void> _ring(ApiClient api) async {
    String title = 'Nova mensagem';
    String body = 'Abra as conversas para ver.';
    try {
      final c = await api.getJson('/api/v1/chat/contacts');
      final from = [for (final i in c['items'] as List) i as J].where((x) => ((x['unread'] as num?) ?? 0) > 0).firstOrNull;
      if (from != null) {
        title = from['admin'] == true ? 'Mensagem do patrão (${from['name']})' : 'Mensagem de ${from['name']}';
        body = (from['last_message'] as String?) ?? body;
      }
    } on ApiException {
      // Sem detalhes: avisa assim mesmo.
    }
    await ChatNotifier.instance.notify(title: title, body: body);
  }

  @override
  Widget build(BuildContext context) {
    final s = EngScope.of(context);
    return IconButton(
      tooltip: _count == 0 ? 'Conversas' : 'Conversas: $_count nova(s)',
      onPressed: () async {
        await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => EngScope(config: s.config, session: s.session, child: const ChatContactsScreen())));
        _load();
      },
      icon: Badge(
        isLabelVisible: _count > 0,
        label: Text('$_count'),
        backgroundColor: EngColors.error,
        child: const Icon(Icons.chat_bubble_outline),
      ),
    );
  }
}

/// Lista de pessoas: patrão vê a equipe toda; a equipe vê o patrão.
class ChatContactsScreen extends StatefulWidget {
  const ChatContactsScreen({super.key});
  @override
  State<ChatContactsScreen> createState() => _ChatContactsScreenState();
}

class _ChatContactsScreenState extends State<ChatContactsScreen> {
  List<J>? _items;
  ApiException? _error;
  VoidCallback? _unsubscribe;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_unsubscribe == null) {
      _unsubscribe = LiveChanges.of(EngScope.of(context).api).subscribe(_load);
      _load();
    }
  }

  @override
  void dispose() {
    _unsubscribe?.call();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final j = await EngScope.of(context).api.getJson('/api/v1/chat/contacts');
      if (mounted) {
        setState(() {
          _items = [for (final i in j['items'] as List) i as J];
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted && _items == null) setState(() => _error = e);
    }
  }

  static const _roles = {
    'ADMIN': 'Patrão', 'BALCAO': 'Balconista', 'MOTORISTA': 'Entregador', 'CONTADOR': 'Contador',
    'COORDENADOR_ENTREGAS': 'Coordenação de entregas', 'CONFERENTE': 'Conferente de recebimento',
  };

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (_error != null) {
      body = ErrorStateView(message: _error!.message, requestId: _error!.requestId, offline: _error!.isNetwork, onRetry: _load);
    } else if (_items == null) {
      body = const LoadingState();
    } else if (_items!.isEmpty) {
      body = const EmptyState(title: 'Ninguém para conversar ainda',
          message: 'Quando o patrão criar os logins da equipe, as pessoas aparecem aqui.');
    } else {
      body = ListView.separated(
        itemCount: _items!.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, i) {
          final c = _items![i];
          final unread = ((c['unread'] as num?) ?? 0).toInt();
          final acks = ((c['pending_acks'] as num?) ?? 0).toInt();
          final role = c['admin'] == true ? 'Patrão' : (_roles[c['role']] ?? '${c['role']}');
          final last = c['last_message'] as String?;
          return ListTile(
            leading: CircleAvatar(
              backgroundColor: EngColors.surface,
              child: Text('${c['name']}'.trim().split(RegExp(r'\s+')).take(2).map((w) => w[0]).join().toUpperCase(),
                  style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
            title: Text('${c['name']}', style: TextStyle(fontWeight: unread > 0 ? FontWeight.w800 : FontWeight.w600)),
            subtitle: Text(last == null ? role : '$role · $last', maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(_hm(c['last_at'] as String?), style: const TextStyle(fontSize: 11, color: EngColors.muted)),
              if (unread > 0)
                Badge(label: Text('$unread'), backgroundColor: EngColors.error)
              else if (acks > 0)
                const Text('pedido a confirmar', style: TextStyle(fontSize: 11, color: EngColors.warning)),
            ]),
            onTap: () async {
              final s = EngScope.of(context);
              await Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => EngScope(config: s.config, session: s.session,
                      child: ChatThreadScreen(withId: '${c['id']}', name: '${c['name']}'))));
              _load();
            },
          );
        },
      );
    }
    return Scaffold(appBar: AppBar(title: const Text('Conversas')), body: EngReadableWidth(child: body));
  }
}

/// Conversa com uma pessoa: mensagens, "pedido" com "Recebi", e campo para escrever.
class ChatThreadScreen extends StatefulWidget {
  const ChatThreadScreen({super.key, required this.withId, required this.name});
  final String withId;
  final String name;
  @override
  State<ChatThreadScreen> createState() => _ChatThreadScreenState();
}

class _ChatThreadScreenState extends State<ChatThreadScreen> {
  List<J>? _items;
  ApiException? _error;
  VoidCallback? _unsubscribe;
  final _text = TextEditingController();
  final _scroll = ScrollController();
  bool _asOrder = false;
  bool _sending = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_unsubscribe == null) {
      _unsubscribe = LiveChanges.of(EngScope.of(context).api).subscribe(_load);
      _load();
    }
  }

  @override
  void dispose() {
    _unsubscribe?.call();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final j = await EngScope.of(context).api.getJson('/api/v1/chat/messages', {'with': widget.withId});
      if (!mounted) return;
      final grew = (_items?.length ?? -1) != (j['items'] as List).length;
      setState(() {
        _items = [for (final i in j['items'] as List) i as J];
        _error = null;
      });
      if (grew) _toEnd();
    } on ApiException catch (e) {
      if (mounted && _items == null) setState(() => _error = e);
    }
  }

  void _toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });

  Future<void> _send() async {
    final body = _text.text.trim();
    if (body.isEmpty || _sending) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _sending = true);
    try {
      await EngScope.of(context).api.sendJson('POST', '/api/v1/chat/messages',
          {'to': widget.withId, 'body': body, 'kind': _asOrder ? 'ORDER' : 'TEXT'});
      _text.clear();
      setState(() => _asOrder = false);
      await _load();
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.isNetwork ? 'Sem conexão: a mensagem não foi enviada.' : e.message)));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _ack(String id) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await EngScope.of(context).api.sendJson('POST', '/api/v1/chat/messages/$id/acknowledgement', null);
      await _load();
      messenger.showSnackBar(const SnackBar(content: Text('Confirmado: o patrão vê que você recebeu.')));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Widget _bubble(J m) {
    final mine = m['mine'] == true;
    final order = m['kind'] == 'ORDER';
    final acked = m['acknowledged_at'] != null;
    final color = mine ? EngColors.green.withValues(alpha: 0.18) : EngColors.surface;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 320),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: order ? (acked ? EngColors.green : EngColors.warning) : EngColors.border),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (order)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(acked ? 'PEDIDO · RECEBIDO ${_hm(m['acknowledged_at'] as String?)}' : 'PEDIDO · AGUARDANDO "RECEBI"',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800,
                      color: acked ? EngColors.green : EngColors.warning)),
            ),
          Text('${m['body']}', style: const TextStyle(fontSize: 15)),
          const SizedBox(height: 4),
          Text('${mine ? 'Você' : m['sender_name']} · ${_hm(m['created_at'] as String?)}'
              '${mine && m['read_at'] != null ? ' · lida' : ''}',
              style: const TextStyle(fontSize: 11, color: EngColors.muted)),
          if (order && !mine && !acked)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: FilledButton.icon(onPressed: () => _ack('${m['id']}'),
                  icon: const Icon(Icons.check), label: const Text('Recebi')),
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final admin = EngScope.of(context).me.admin;
    Widget list;
    if (_error != null) {
      list = _error!.isForbidden || _error!.status == 404
          ? const ForbiddenStateView()
          : ErrorStateView(message: _error!.message, requestId: _error!.requestId, offline: _error!.isNetwork, onRetry: _load);
    } else if (_items == null) {
      list = const LoadingState();
    } else if (_items!.isEmpty) {
      list = EmptyState(title: 'Nenhuma mensagem ainda', message: 'Escreva abaixo para falar com ${widget.name}.');
    } else {
      list = ListView(controller: _scroll, padding: const EdgeInsets.all(12), children: [for (final m in _items!) _bubble(m)]);
    }
    return Scaffold(
      appBar: AppBar(title: Text(widget.name)),
      body: EngReadableWidth(
        child: Column(children: [
          Expanded(child: list),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (admin)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: _asOrder,
                    onChanged: (v) => setState(() => _asOrder = v),
                    title: const Text('Enviar como pedido (pede "Recebi")'),
                  ),
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _text,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: 2000,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(
                          hintText: _asOrder ? 'Ex.: Pedro vem retirar 10 canas de 2' : 'Mensagem', counterText: ''),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                      tooltip: 'Enviar', onPressed: _sending ? null : _send, icon: const Icon(Icons.send)),
                ]),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}
