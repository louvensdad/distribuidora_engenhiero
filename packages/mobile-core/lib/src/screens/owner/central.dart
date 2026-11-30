import 'dart:convert';

import 'package:engenheiro_design/engenheiro_design.dart';
import 'package:material_ui/material_ui.dart';

import '../../labels.dart';
import '../../scope.dart';
import '../inventory_screens.dart' show ReceiptDetailScreen;
import 'approvals.dart';
import 'kit.dart';
import 'operation.dart';
import 'team.dart' show EmployeeScreen;

/// Abrir a origem de um movimento no próprio app (W16 no celular). A tela de destino aplica de novo a permissão.
/// Registro sem tela de detalhe própria abre o histórico daquele registro.
typedef OriginOpener = Future<void> Function(BuildContext context, String id);
final Map<String, OriginOpener> originOpeners = {
  'order': (c, id) => pushScreen(c, 'Pedido', OwnerOrderScreen(id: id)),
  'trip': (c, id) => pushScreen(c, 'Viagem', OwnerTripScreen(id: id)),
  'vehicle': (c, id) => pushScreen(c, 'Veículo', OwnerVehicleScreen(id: id)),
  'product': (c, id) => pushScreen(c, 'Produto', ProductScreen(id: id)),
  'employee': (c, id) => pushScreen(c, 'Funcionário', EmployeeScreen(id: id)),
  'inventory_receipt': (c, id) => pushRaw(c, ReceiptDetailScreen(id: id)),
  'tax_obligation': (c, id) => openApproval(c, {'kind': 'TAX', 'id': id}),
  'payroll_run': (c, id) => openApproval(c, {'kind': 'PAYROLL', 'id': id}),
  'expense': (c, id) => openApproval(c, {'kind': 'EXPENSE', 'id': id}),
  'vehicle_expense': (c, id) =>
      openApproval(c, {'kind': 'VEHICLE_EXPENSE', 'id': id}),
  'inventory_loss': (c, id) => openApproval(c, {'kind': 'LOSS', 'id': id}),
};

final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);
const historyRecordTypes = {
  'order': 'Pedido',
  'customer': 'Cliente',
  'supplier': 'Fornecedor',
  'vehicle': 'Veículo',
  'trip': 'Viagem',
};

Future<void> openOrigin(BuildContext context, String? type, String? id) async {
  if (type == null || id == null || !_uuid.hasMatch(id)) return;
  final opener = originOpeners[type];
  if (opener != null) return opener(context, id);
  await pushScreen(
    context,
    'Histórico: ${labelOf(entityLabels, type)}',
    HistoryScreen(entityType: type, entityId: id),
  );
}

const _sectors = [
  ('COUNTER', 'Retirada e fornecedores', 'box', 'Balcão, caixa, estoque e recebimentos'),
  ('DELIVERY', 'Entregas e frota', 'truck', 'Pedidos, viagens, motoristas e veículos'),
  ('ACCOUNTING', 'Contabilidade', 'tax', 'Guias, folha, notas e documentos'),
];

Color _sectorColor(String sector) => switch (sector) {
      'DELIVERY' => EngColors.cyan,
      'ACCOUNTING' => EngColors.warning,
      _ => EngColors.green,
    };

String _pendingText(int n) => switch (n) { 0 => 'Nada esperando sua decisão', 1 => '1 decisão no setor', _ => '$n decisões no setor' };

/// P03 — central dos três setores (redesign v2, desenho patrao-central): um cartão por setor com o que espera decisão,
/// o último movimento real e os atalhos; o detalhe abre ao tocar. O dono age com a própria conta (fica em nome dele).
class OwnerCentralScreen extends StatelessWidget {
  const OwnerCentralScreen({super.key, this.enter = const {}});

  /// Atalhos "Entrar no setor" (rótulo → tela), por setor.
  final Map<String, List<(String, Widget)>> enter;
  @override
  Widget build(BuildContext context) {
    final me = EngScope.of(context).me;
    return JsonView(
      live: true,
      load: (api) async {
        final out = <String, dynamic>{'approvals': await api.getJson('/api/v1/approvals')};
        if (me.can('audit.view')) {
          for (final s in _sectors) {
            out[s.$1] = await api.getJson('/api/v1/audit-events', {'sector': s.$1, 'limit': '1', 'result': 'SUCCESS'});
          }
        }
        return out;
      },
      builder: (context, d, reload) {
        final counts = {for (final s in items(d['approvals'] as J, 'sectors')) str(s['sector']): s['pending'] as int? ?? 0};
        final pending = items(d['approvals'] as J).length;
        return [
          const EngPageHeader(
            eyebrow: 'SUPERVISÃO DOS TRÊS APLICATIVOS',
            title: 'Tudo sob controle.',
            subtitle: 'Entre no setor e acompanhe cada movimento. O que você fizer fica registrado em seu nome.',
          ),
          EngNoticeCard(
            attention: pending > 0,
            title: pending == 0 ? 'Nada esperando sua decisão' : 'Decisões esperando você',
            message: pending == 0 ? 'Aprovar não paga: pagamento é outra etapa.' : 'Revise antes de aprovar · de todos os setores',
            count: pending == 0 ? null : pending,
            onTap: () async {
              await pushScreen(context, 'Aprovações', const ApprovalsScreen());
              reload();
            },
          ),
          const SizedBox(height: 12),
          for (final s in _sectors)
            Builder(builder: (context) {
              final last = d[s.$1] == null ? null : items(d[s.$1] as J).firstOrNull;
              final shortcuts = enter[s.$1] ?? const <(String, Widget)>[];
              final n = counts[s.$1] ?? 0;
              Future<void> open() async {
                await pushScreen(context, s.$2, OwnerSectorScreen(sector: s.$1, enter: shortcuts));
                reload();
              }
              return _SectorCard(
                icon: s.$3,
                color: _sectorColor(s.$1),
                title: s.$2,
                subtitle: s.$4,
                pending: _pendingText(n),
                attention: n > 0,
                shortcuts: shortcuts,
                history: last == null
                    ? (d[s.$1] == null ? 'Histórico por pessoa e registro' : 'Sem movimentos ainda.')
                    : 'Último: ${brDateTime(last['occurred_at'])} · ${last['actor_name'] ?? 'Sistema'} ${labelOf(auditActionLabels, str(last['action'])).toLowerCase()}',
                onOpen: open,
              );
            }),
        ];
      },
    );
  }
}

/// Cartão de setor da Central: selo, nome e descrição; decisões e "Abrir setor"; atalhos; última linha do histórico.
class _SectorCard extends StatelessWidget {
  const _SectorCard({required this.icon, required this.color, required this.title, required this.subtitle, required this.pending,
      required this.attention, required this.shortcuts, required this.history, required this.onOpen});
  final String icon;
  final Color color;
  final String title;
  final String subtitle;
  final String pending;
  final bool attention;
  final List<(String, Widget)> shortcuts;
  final String history;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: EngColors.surface,
          borderRadius: BorderRadius.circular(EngSize.radiusPanel - 4),
          border: Border.all(color: EngColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            InkWell(
              onTap: onOpen,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  EngIconBadge(icon, color: color),
                  const SizedBox(width: 12),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(subtitle, style: const TextStyle(color: EngColors.muted, fontSize: 12)),
                  ])),
                  const EngIcon('arrow', size: 16, color: EngColors.muted),
                ]),
              ),
            ),
            const Divider(height: 1, indent: 14, endIndent: 14),
            InkWell(
              onTap: onOpen,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: EngSize.touchTarget),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(children: [
                    Expanded(child: Text(pending,
                        style: TextStyle(fontSize: 13, color: attention ? EngColors.warning : EngColors.text))),
                    const Text('Abrir setor', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
                  ]),
                ),
              ),
            ),
            const Divider(height: 1, indent: 14, endIndent: 14),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (shortcuts.isNotEmpty) ...[
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final (label, screen) in shortcuts) EngTag(label, onTap: () => pushScreen(context, label, screen)),
                  ]),
                  const SizedBox(height: 12),
                ],
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Padding(padding: EdgeInsets.only(top: 1), child: EngIcon('clock', size: 14, color: EngColors.muted)),
                  const SizedBox(width: 6),
                  Expanded(child: Text(history, style: const TextStyle(color: EngColors.muted, fontSize: 12))),
                ]),
              ]),
            ),
          ]),
        ),
      );
}

/// Detalhe de um setor a partir da Central: decisões pendentes, últimos movimentos (cada um abre a origem), histórico
/// do setor e as telas para agir nele.
class OwnerSectorScreen extends StatelessWidget {
  const OwnerSectorScreen({super.key, required this.sector, this.enter = const []});
  final String sector;
  final List<(String, Widget)> enter;
  @override
  Widget build(BuildContext context) {
    final me = EngScope.of(context).me;
    return JsonView(
      live: true,
      load: (api) async => {
        'approvals': await api.getJson('/api/v1/approvals'),
        if (me.can('audit.view')) 'events': await api.getJson('/api/v1/audit-events', {'sector': sector, 'limit': '8', 'result': 'SUCCESS'}),
      },
      builder: (context, d, reload) {
        final n = {for (final s in items(d['approvals'] as J, 'sectors')) str(s['sector']): s['pending'] as int? ?? 0}[sector] ?? 0;
        return [
          if (enter.isNotEmpty) ...[
            FilledButton(onPressed: () => pushScreen(context, enter.first.$1, enter.first.$2), child: Text('Abrir ${enter.first.$1.toLowerCase()}')),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (label, screen) in enter.skip(1)) OutlinedButton(onPressed: () => pushScreen(context, label, screen), child: Text(label)),
            ]),
            const SizedBox(height: 12),
          ],
          EngNoticeCard(
            attention: n > 0,
            title: _pendingText(n),
            message: 'Pendências deste setor',
            onTap: n == 0 ? null : () async {
              await pushScreen(context, 'Aprovações', const ApprovalsScreen());
              reload();
            },
          ),
          const SectionTitle('Últimos movimentos'),
          if (d['events'] == null)
            const Text('Histórico de movimentos exige a permissão de histórico.', style: TextStyle(color: EngColors.muted))
          else ...[
            if (items(d['events'] as J).isEmpty) const Text('Sem movimentos ainda.', style: TextStyle(color: EngColors.muted)),
            for (final e in items(d['events'] as J))
              RowCard(
                title: '${e['actor_name'] ?? 'Sistema'} ${labelOf(auditActionLabels, str(e['action']))}',
                subtitle: '${brDateTime(e['occurred_at'])}${e['client_id'] == null ? '' : ' · ${labelOf(clientLabels, str(e['client_id']))}'}',
                onTap: () => openOrigin(context, strOrNull(e['entity_type']), strOrNull(e['entity_id'])),
              ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => pushScreen(context, 'Histórico: ${labelOf(sectorNames, sector)}', HistoryScreen(sector: sector)),
              child: const Text('Histórico do setor (filtrar pessoa)'),
            ),
          ],
        ];
      },
    );
  }
}

/// P10 — cada movimento, com autor: filtros por período, pessoa, app, setor e registro; abre o detalhe com o que mudou.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key, this.sector, this.entityType, this.entityId});
  final String? sector;
  final String? entityType;
  final String? entityId;
  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  String? _actor;
  String? _client;
  late String? _sector = widget.sector;
  String? _recordType;
  String? _result;
  final _from = TextEditingController();
  final _to = TextEditingController();
  Map<String, String> _people = const {};
  Map<String, String?> _q = const {};

  @override
  void initState() {
    super.initState();
    _apply();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_people.isEmpty && EngScope.of(context).me.can('users.view')) {
      _loadPeople();
    }
  }

  Future<void> _loadPeople() async {
    try {
      final p = await EngScope.of(context).api.users();
      if (mounted) {
        setState(
          () => _people = {for (final u in p.items) u.id: u.displayName},
        );
      }
    } catch (_) {}
  }

  void _apply() => setState(
    () => _q = {
      'actor_user_id': _actor,
      'client_id': _client,
      'sector': _sector,
      'entity_type': widget.entityType ?? _recordType,
      'result': _result,
      'from': _from.text.trim(),
      'to': _to.text.trim(),
      'entity_id': widget.entityId,
    },
  );

  Widget _drop(
    String label,
    String? value,
    Map<String, String> opts,
    void Function(String?) set,
  ) => DropdownButtonFormField<String?>(
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      const DropdownMenuItem<String?>(value: null, child: Text('Todos')),
      for (final e in opts.entries)
        DropdownMenuItem<String?>(
          value: e.key,
          child: Text(e.value, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: (v) {
      set(v);
      _apply();
    },
  );

  @override
  Widget build(BuildContext context) => CursorList(
    path: '/api/v1/audit-events',
    query: _q,
    empty: 'Nenhum movimento com esses filtros.',
    header: [
      if (widget.entityType == null)
        ExpansionTile(
          title: const Text('Filtros'),
          tilePadding: EdgeInsets.zero,
          children: [
            if (_people.isNotEmpty)
              _drop('Pessoa', _actor, _people, (v) => _actor = v),
            _drop('App de origem', _client, clientLabels, (v) => _client = v),
            _drop(
              'Tipo de registro',
              _recordType,
              historyRecordTypes,
              (v) => _recordType = v,
            ),
            _drop('Setor', _sector, const {
              'COUNTER': 'Retirada',
              'DELIVERY': 'Entregas',
              'ACCOUNTING': 'Contabilidade',
            }, (v) => _sector = v),
            _drop('Resultado', _result, const {
              'SUCCESS': 'Feito',
              'DENIED': 'Negado',
              'FAILURE': 'Falhou',
            }, (v) => _result = v),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _from,
                    decoration: const InputDecoration(
                      labelText: 'De (AAAA-MM-DD)',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _to,
                    decoration: const InputDecoration(
                      labelText: 'Até, exclusive',
                    ),
                  ),
                ),
              ],
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _apply,
                child: const Text('Aplicar período'),
              ),
            ),
          ],
        ),
    ],
    itemBuilder: (context, e, reload) => Card(
      child: ListTile(
        title: Text(
          '${e['actor_name'] ?? (e['actor_kind'] == 'SERVICE' ? 'Integração' : 'Sistema')} — '
          '${labelOf(auditActionLabels, str(e['action']))}',
        ),
        subtitle: Text(
          [
            brDateTime(e['occurred_at']),
            if (e['client_id'] != null)
              labelOf(clientLabels, str(e['client_id'])),
            if (e['entity_type'] != null)
              labelOf(entityLabels, str(e['entity_type'])),
            if (e['result'] != 'SUCCESS')
              labelOf(const {
                'DENIED': 'NEGADO',
                'FAILURE': 'FALHOU',
              }, str(e['result'])),
          ].join(' · '),
        ),
        onTap: () => pushScreen(
          context,
          'Movimento',
          AuditEventScreen(id: str(e['id'])),
        ),
      ),
    ),
  );
}

/// Detalhe de um movimento: quem, quando, por qual app, o que mudou (campos autorizados; sensível sai "•••") e a origem.
class AuditEventScreen extends StatelessWidget {
  const AuditEventScreen({super.key, required this.id});
  final String id;
  @override
  Widget build(BuildContext context) => JsonView(
    load: (api) => api.getJson('/api/v1/audit-events/$id'),
    builder: (context, d, reload) {
      final e = d['event'] as J;
      final masked = (d['masked_fields'] as List? ?? const []).cast<String>();
      return [
        Text(
          labelOf(auditActionLabels, str(e['action'])),
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
        KV(
          'Quem',
          str(
            e['actor_name'] ??
                (e['actor_kind'] == 'SERVICE' ? 'Integração' : 'Sistema'),
          ),
        ),
        KV('Quando', brDateTime(e['occurred_at'])),
        if (e['client_id'] != null)
          KV('Por', labelOf(clientLabels, str(e['client_id']))),
        KV(
          'Resultado',
          labelOf(const {
            'SUCCESS': 'Feito',
            'DENIED': 'Negado',
            'FAILURE': 'Falhou',
          }, str(e['result'])),
        ),
        if (e['reason'] != null) KV('Motivo', str(e['reason'])),
        if (e['entity_type'] != null)
          KV('Registro', labelOf(entityLabels, str(e['entity_type']))),
        KV('Protocolo', str(e['request_id'])),
        const SectionTitle('O que mudou'),
        if (d['changes'] == null)
          const Text(
            'Sem detalhes registrados.',
            style: TextStyle(color: EngColors.muted),
          )
        else ...[
          // Redesign v2 (desenho patrao-historico): antes e depois legíveis; o servidor já trocou o sensível por "•••".
          for (final (k, v) in changeRows(d['changes'])) KV(k, v),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Dados técnicos', style: TextStyle(fontSize: 13, color: EngColors.muted)),
            children: [
              SelectableText(
                const JsonEncoder.withIndent('  ').convert(d['changes']),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ],
          ),
        ],
        if (masked.isNotEmpty)
          Text(
            'Ocultos pela sua permissão de campos: ${masked.join(', ')}',
            style: const TextStyle(color: EngColors.muted, fontSize: 12),
          ),
        if (e['entity_type'] != null && e['entity_id'] != null) ...[
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () =>
                openOrigin(context, str(e['entity_type']), str(e['entity_id'])),
            child: const Text('Abrir origem'),
          ),
          OutlinedButton(
            onPressed: () => pushScreen(
              context,
              'Histórico do registro',
              HistoryScreen(
                entityType: str(e['entity_type']),
                entityId: str(e['entity_id']),
              ),
            ),
            child: const Text('Todos os movimentos deste registro'),
          ),
        ],
      ];
    },
  );
}

/// Nomes de campos comuns no histórico (o resto aparece com a chave legível).
const _changeKeyLabels = {
  'before': 'Antes', 'after': 'Depois', 'amount': 'Valor', 'state': 'Situação', 'reason': 'Motivo', 'note': 'Observação',
  'kind': 'Tipo', 'order': 'Pedido', 'trip': 'Viagem', 'odometer': 'Odômetro', 'difference': 'Diferença',
  'cash_declared': 'Dinheiro entregue', 'cash_expected': 'Dinheiro a prestar', 'competence': 'Competência', 'format': 'Formato',
  'from': 'De', 'to': 'Até', 'branch': 'Unidade', 'requested_action': 'Pedido ao escritório', 'complete': 'Completa',
  'with_payment': 'Com pagamento', 'counted': 'Contado', 'expected': 'Esperado', 'total': 'Total', 'title': 'Título',
  'target': 'Meta', 'metric': 'Indicador', 'name': 'Nome', 'price': 'Preço', 'previous_price': 'Preço anterior',
  'method': 'Meio', 'unit': 'Unidade de medida', 'liters': 'Litros', 'plate': 'Placa', 'template': 'Modelo de acesso',
  'fields_changed': 'Campos alterados', 'opening_float': 'Fundo de abertura', 'paid_with': 'Pago com', 'number': 'Número',
};

/// "O que mudou" em linhas: antes/depois lado a lado quando o registro traz os dois; listas e objetos resumidos.
List<(String, String)> changeRows(Object? changes) {
  String show(Object? v) => switch (v) {
        null => '—',
        true => 'sim',
        false => 'não',
        List l => l.isEmpty ? '—' : l.map(show).join(', '),
        Map m => m.entries.map((e) => '${_changeKeyLabels[e.key] ?? '${e.key}'.replaceAll('_', ' ')}: ${show(e.value)}').join('; '),
        _ => '$v',
      };
  // Valores em dinheiro gravados como decimal em texto ("75.00") → "R$ 75,00"; o resto como veio.
  const money = {'amount', 'cash_declared', 'cash_expected', 'difference', 'total', 'price', 'previous_price', 'counted',
    'expected', 'opening_float', 'net', 'discount', 'opening_balance'};
  String cell(String k, Object? v) => money.contains(k) && v is String && RegExp(r'^-?\d+(\.\d+)?$').hasMatch(v) ? formatMoney(v) : show(v);
  if (changes is! Map) return [('Registro', show(changes))];
  final m = changes.cast<String, dynamic>();
  final rows = <(String, String)>[];
  if (m.containsKey('before') && m.containsKey('after')) rows.add(('Antes → depois', '${show(m['before'])} → ${show(m['after'])}'));
  for (final e in m.entries) {
    if (rows.isNotEmpty && (e.key == 'before' || e.key == 'after')) continue;
    rows.add((_changeKeyLabels[e.key] ?? e.key.replaceAll('_', ' '), cell(e.key, e.value)));
  }
  return rows;
}
