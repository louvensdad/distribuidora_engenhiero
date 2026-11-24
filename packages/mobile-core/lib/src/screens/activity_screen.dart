import 'package:engenheiro_api/engenheiro_api.dart';
import 'package:engenheiro_design/engenheiro_design.dart';
import 'package:material_ui/material_ui.dart';
import '../labels.dart';
import '../scope.dart';
import 'owner/central.dart' show AuditEventScreen;
import 'owner/kit.dart' show pushScreen;
import 'reports_screens.dart' show isoDate, todaySaoPaulo;

/// Histórico com ator real e horário do servidor; opcionalmente só um app de origem (Central do patrão).
/// Redesign v2 (desenho retirada-historico): filtro de período feito pelo servidor (`from`/`to`), e "Ver registro"
/// só para quem tem `audit.view` (o servidor exige essa permissão no detalhe).
class ActivityScreen extends StatefulWidget {
  const ActivityScreen({super.key, this.clientId, this.emptyMessage});
  final String? clientId;
  final String? emptyMessage;
  @override
  State<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends State<ActivityScreen> {
  List<AuditEvent>? _items;
  String? _cursor;
  ApiException? _error;
  bool _more = false;

  /// Dias para trás a partir de hoje (fuso comercial); nulo = sem filtro de período.
  int? _days;
  static const _periods = <(String, int?)>[('Hoje', 0), ('7 dias', 6), ('30 dias', 29), ('Todos', null)];

  ({String? from, String? to}) get _range {
    final d = _days;
    if (d == null) return (from: null, to: null);
    final today = todaySaoPaulo();
    return (from: isoDate(today.subtract(Duration(days: d))), to: isoDate(today.add(const Duration(days: 1))));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_items == null && _error == null) _load();
  }

  Future<void> _load() async {
    setState(() {
      _items = null;
      _error = null;
    });
    try {
      final r = _range;
      final p = await EngScope.of(context).api.auditEvents(clientId: widget.clientId, from: r.from, to: r.to);
      if (mounted) {
        setState(() {
          _items = p.items;
          _cursor = p.nextCursor;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _loadMore() async {
    setState(() => _more = true);
    try {
      final r = _range;
      final p = await EngScope.of(context).api.auditEvents(clientId: widget.clientId, cursor: _cursor, from: r.from, to: r.to);
      setState(() {
        _items = [...?_items, ...p.items];
        _cursor = p.nextCursor;
      });
    } finally {
      if (mounted) setState(() => _more = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      if (_error!.isForbidden) return const ForbiddenStateView();
      return ErrorStateView(message: _error!.message, requestId: _error!.requestId, offline: _error!.isNetwork, onRetry: _load);
    }
    final items = _items;
    final filters = Wrap(spacing: 8, runSpacing: 8, children: [
      for (final (label, days) in _periods)
        ChoiceChip(label: Text(label), selected: _days == days, onSelected: (_) {
          if (_days == days) return;
          _days = days;
          _load();
        }),
    ]);
    if (items == null) return Column(children: [Padding(padding: const EdgeInsets.all(16), child: filters), const Expanded(child: LoadingState())]);
    if (items.isEmpty) {
      return Column(children: [
        Padding(padding: const EdgeInsets.all(16), child: filters),
        Expanded(child: EmptyState(title: 'Nenhum movimento', message: _days == null ? widget.emptyMessage : 'Nada neste período.')),
      ]);
    }
    final canOpen = EngScope.of(context).me.can('audit.view');
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: 1 + items.length + (_cursor != null ? 1 : 0),
        separatorBuilder: (_, i) => i == 0 ? const SizedBox(height: 8) : const Divider(height: 16),
        itemBuilder: (context, i) {
          if (i == 0) return filters;
          i -= 1;
          if (i == items.length) {
            return OutlinedButton(onPressed: _more ? null : _loadMore, child: Text(_more ? 'Carregando…' : 'Carregar mais'));
          }
          final e = items[i];
          final denied = e.result != 'SUCCESS';
          final row = Semantics(
            container: true,
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.only(top: 2, right: 12),
                child: EngIcon(denied ? 'lock' : 'history', size: 20, color: denied ? EngColors.error : EngColors.cyan),
              ),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text.rich(TextSpan(children: [
                    TextSpan(text: e.actorName ?? (e.actorKind == 'SERVICE' ? 'Serviço do sistema' : 'Não identificado'),
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    TextSpan(text: ' ${labelOf(auditActionLabels, e.action)}'),
                    if (denied) TextSpan(text: e.result == 'DENIED' ? ' (negado)' : ' (falhou)', style: const TextStyle(color: EngColors.error)),
                  ])),
                  const SizedBox(height: 2),
                  Text([
                    formatDateTime(e.occurredAt),
                    if (e.clientId != null) labelOf(clientLabels, e.clientId!),
                    if (e.reason != null) 'Motivo: ${e.reason}',
                  ].join(' · '), style: const TextStyle(color: EngColors.muted, fontSize: 13)),
                ]),
              ),
              if (canOpen) const Padding(padding: EdgeInsets.only(left: 8), child: EngIcon('arrow', size: 18, color: EngColors.muted)),
            ]),
          );
          if (!canOpen) return row;
          return InkWell(
            onTap: () => pushScreen(context, 'Movimento', AuditEventScreen(id: e.id)),
            child: ConstrainedBox(constraints: const BoxConstraints(minHeight: EngSize.touchTarget), child: row),
          );
        },
      ),
    );
  }
}
