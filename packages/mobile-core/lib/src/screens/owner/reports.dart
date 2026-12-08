import 'package:engenheiro_api/engenheiro_api.dart' show ApiException, VehicleInfo;
import 'package:engenheiro_design/engenheiro_design.dart';
import 'package:material_ui/material_ui.dart';
import '../../labels.dart';
import '../../scope.dart';
import '../../engenheiro_app.dart' show EngTabs;
import '../reports_screens.dart' show Columns3DChart, ReportsScreen, isoDate, todaySaoPaulo;
import '../../rodizio.dart';
import 'central.dart';
import 'finance.dart' show ExpensesScreen, expenseCategories;
import 'ai.dart' show OwnerAiScreen;
import 'kit.dart';
import 'operation.dart' show OwnerOrdersScreen, OwnerTripsScreen;

/// Aba Relatórios do dono (desenho escuro "Entenda o resultado."): duas vistas, Resultado e Categorias.
/// Resultado: o número do período, as colunas 3D com opção 2D e a tabela com os mesmos valores (prontos do servidor;
/// nada recalculado aqui), exportação, metas e os demais relatórios. Categorias: despesas do mês por categoria.
class OwnerReportsHub extends StatefulWidget {
  const OwnerReportsHub({super.key});
  @override
  State<OwnerReportsHub> createState() => _OwnerReportsHubState();
}

class _OwnerReportsHubState extends State<OwnerReportsHub> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final header = [
      const EngPageHeader(eyebrow: 'RELATÓRIOS', title: 'Entenda o resultado.'),
      EngSegmented(options: const ['Resultado', 'Categorias'], selected: _tab, onChanged: (i) => setState(() => _tab = i)),
      const SizedBox(height: 14),
    ];
    if (_tab == 1) return CategoriesScreen(key: const ValueKey('categorias'), header: header);
    final me = EngScope.of(context).me;
    final today = todayIso();
    return JsonView(key: const ValueKey('resultado'), live: true,
        load: (api) => api.getJson('/api/v1/reports/overview', {'period': 'MONTH', 'date': today}),
        builder: (context, r, reload) {
      final res = (r['result'] as J?) ?? const <String, dynamic>{};
      final hidden = (r['hidden'] as List? ?? const []).cast<String>();
      String? money(String k) => hidden.contains(k) ? 'oculto' : (res[k] == null ? null : formatMoney(strOrNull(res[k])));
      final profit = hidden.contains('profit') ? null : strOrNull(res['profit']);
      final loss = profit != null && profit.startsWith('-');
      final profitColor = profit == null ? EngColors.muted : (loss ? EngColors.error : EngColors.green);
      final chart = [for (final c in (r['chart'] as List? ?? const [])) c as J];
      final canExport = me.can('reports.export') || me.can('reports.print');
      final label = str(r['label']);
      Widget line(String text, String? value, {bool last = false, Color? color}) => Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: last ? null : const BoxDecoration(border: Border(bottom: BorderSide(color: EngColors.border))),
            child: Row(children: [
              Expanded(child: Text(text, style: const TextStyle(color: EngColors.muted, fontSize: 13))),
              Text(value ?? 'a consultar', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color ?? EngColors.text,
                  fontFeatures: const [FontFeature.tabularFigures()])),
            ]),
          );
      return [
        ...header,
        Row(children: [
          Expanded(child: Text(label.isEmpty ? '' : '${label[0].toUpperCase()}${label.substring(1)}',
              style: const TextStyle(color: EngColors.muted, fontSize: 13))),
          const EngPill('Mês'),
        ]),
        const SizedBox(height: 12),
        Semantics(
          container: true,
          label: 'Resultado do período: ${money('profit') ?? 'a consultar'}',
          child: Card(child: Padding(padding: const EdgeInsets.all(18), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Resultado do período', style: TextStyle(color: EngColors.muted, fontSize: 13)),
            const SizedBox(height: 8),
            FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
                child: Text(money('profit') ?? 'A consultar', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w600, color: profitColor,
                    fontFeatures: const [FontFeature.tabularFigures()]))),
            const SizedBox(height: 10),
            if (profit != null)
              EngPill(loss ? 'Prejuízo no período' : 'Lucro no período', color: profitColor,
                  background: profitColor.withValues(alpha: 0.16)),
            const SizedBox(height: 8),
            const Text('Por competência · caixa não é lucro', style: TextStyle(color: EngColors.muted, fontSize: 12)),
          ]))),
        ),
        if (r['source'] == 'SNAPSHOT')
          const Padding(padding: EdgeInsets.only(top: 8),
              child: Text('Mês fechado: valores do retrato gravado no fechamento.', style: TextStyle(color: EngColors.violet))),
        if (hidden.isNotEmpty)
          const Padding(padding: EdgeInsets.only(top: 8),
              child: Text('CMV, perdas e lucro ocultos pela sua permissão.', style: TextStyle(color: EngColors.warning))),
        const SizedBox(height: 12),
        if (chart.isNotEmpty) ...[_ChartCard(columns: chart, label: label), const SizedBox(height: 12)],
        Card(child: Padding(padding: const EdgeInsets.fromLTRB(16, 6, 16, 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          line('Vendas líquidas', money('net_revenue')),
          if (res.containsKey('cogs') || hidden.contains('cogs')) line('CMV', money('cogs')),
          line('Despesas', money('expenses_total')),
          if (res.containsKey('losses') || hidden.contains('losses')) line('Perdas', money('losses')),
          line(profit == null ? 'Resultado' : (loss ? 'Prejuízo' : 'Lucro'), money('profit'), last: true,
              color: profit == null ? null : profitColor),
          if (r['formula'] != null) Text(str(r['formula']), style: const TextStyle(color: EngColors.muted, fontSize: 11)),
        ]))),
        const SizedBox(height: 12),
        Row(children: [
          if (me.can('ai.view'))
            Expanded(child: _ActionTile(icon: 'ai', label: 'Explicar com IA', onTap: () {
              if (!EngTabs.open(context, 'ia')) pushScreen(context, 'IA', const OwnerAiScreen());
            })),
          if (me.can('ai.view') && canExport) const SizedBox(width: 10),
          if (canExport)
            Expanded(child: _ActionTile(icon: 'export', label: 'Exportar',
                onTap: () => pushScreen(context, 'Exportar relatório', const ExportReportScreen()))),
        ]),
        const EngGroupTitle('Mais relatórios'),
        EngGroupCard(children: [
          if (me.can('goals.view'))
            EngGroupTile(icon: 'target', title: 'Metas', subtitle: 'Andamento e evolução de cada meta',
                onTap: () => pushScreen(context, 'Metas', const GoalsAdminScreen())),
          EngGroupTile(icon: 'report', title: 'Resultado detalhado', subtitle: 'Dia, semana ou mês; comparação e quantidade',
              onTap: () => pushScreen(context, 'Resultado', const ReportsScreen())),
          EngGroupTile(icon: 'search', color: EngColors.cyan, title: 'De onde vem cada total', subtitle: 'Os lançamentos e o registro de origem',
              onTap: () => pushScreen(context, 'De onde vem cada total', const TotalsOriginScreen())),
          EngGroupTile(icon: 'shield', color: EngColors.cyan, title: 'Conferência do mês com a operação',
              subtitle: 'Entregas, estoque, caixas e livro × relatório',
              onTap: () => pushScreen(context, 'Conferência do mês', const PilotReconciliationScreen())),
          EngGroupTile(icon: 'users', color: EngColors.warning, title: 'Ranking de clientes', subtitle: 'Receita, quantidade, margem e prazo',
              onTap: () => pushScreen(context, 'Ranking de clientes', const CustomerRankingScreen())),
        ]),
      ];
    });
  }
}

/// Botão em cartão com ícone em cima (ex.: "Explicar com IA", "Exportar").
class _ActionTile extends StatelessWidget {
  const _ActionTile({required this.icon, required this.label, required this.onTap});
  final String icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
        color: EngColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(EngSize.radiusControl + 2),
            side: const BorderSide(color: EngColors.border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Column(children: [
              EngIcon(icon, size: 18, color: EngColors.text),
              const SizedBox(height: 8),
              Text(label, style: const TextStyle(fontSize: 13)),
            ]),
          ),
        ),
      );
}

/// Cartão do gráfico: colunas 3D (profundidade fixa, mesma escala) com troca para 2D; sem animação, já fica 2D.
class _ChartCard extends StatefulWidget {
  const _ChartCard({required this.columns, required this.label});
  final List<J> columns;
  final String label;
  @override
  State<_ChartCard> createState() => _ChartCardState();
}

class _ChartCardState extends State<_ChartCard> {
  bool _flat = false;
  @override
  Widget build(BuildContext context) {
    final noMotion = MediaQuery.of(context).disableAnimations;
    final flat = _flat || noMotion;
    return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Como o resultado se forma', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
          SizedBox(height: 2),
          Text('R\$ · valores do servidor', style: TextStyle(color: EngColors.muted, fontSize: 11)),
        ])),
        Tooltip(
          message: flat ? 'Mostrar em 3D' : 'Mostrar em 2D',
          child: Material(
            color: EngColors.selected,
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: noMotion ? null : () => setState(() => _flat = !_flat),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: EngSize.touchTarget, minHeight: 36),
                child: Center(child: Text(flat ? '2D' : '3D',
                    semanticsLabel: flat ? 'Gráfico em 2D' : 'Gráfico em 3D',
                    style: const TextStyle(color: EngColors.green, fontSize: 12, fontWeight: FontWeight.w600))),
              ),
            ),
          ),
        ),
      ]),
      const SizedBox(height: 8),
      Columns3DChart(columns: widget.columns, flat: flat),
      Text('${widget.label} · altura proporcional ao valor, escala única.',
          style: const TextStyle(color: EngColors.muted, fontSize: 11)),
    ])));
  }
}

class _PeriodBar extends StatelessWidget {
  const _PeriodBar({required this.period, required this.date, required this.onChange});
  final String period;
  final String date;
  final void Function(String period, String date) onChange;
  @override
  Widget build(BuildContext context) {
    final c = TextEditingController(text: date);
    return Row(children: [
      Expanded(child: DropdownButtonFormField<String>(initialValue: period, isExpanded: true, decoration: const InputDecoration(labelText: 'Período'),
          items: const [DropdownMenuItem(value: 'DAY', child: Text('Dia')), DropdownMenuItem(value: 'WEEK', child: Text('Semana')),
            DropdownMenuItem(value: 'MONTH', child: Text('Mês'))],
          onChanged: (v) => onChange(v ?? 'MONTH', c.text))),
      const SizedBox(width: 8),
      Expanded(child: TextField(controller: c, decoration: const InputDecoration(labelText: 'Data (AAAA-MM-DD)'),
          onSubmitted: (v) => onChange(period, v.trim()))),
    ]);
  }
}

/// "Abre a origem do total": cada linha do resultado lista os lançamentos que a compõem, com autor e registro de origem.
class TotalsOriginScreen extends StatefulWidget {
  const TotalsOriginScreen({super.key});
  @override
  State<TotalsOriginScreen> createState() => _TotalsOriginScreenState();
}

class _TotalsOriginScreenState extends State<TotalsOriginScreen> {
  String _period = 'MONTH';
  String _date = todayIso();
  Key _k = UniqueKey();
  @override
  Widget build(BuildContext context) {
    final me = EngScope.of(context).me;
    final q = {'period': _period, 'date': _date};
    return JsonView(key: _k, load: (api) => api.getJson('/api/v1/reports/overview', q), builder: (context, r, reload) {
      final hidden = (r['hidden'] as List? ?? const []).cast<String>();
      Widget line(J x) => RowCard(
            title: str(x['label']),
            trailing: x['amount'] == null ? 'oculto' : formatMoney(strOrNull(x['amount'])),
            subtitle: (x['accounts'] as List? ?? const []).isEmpty ? null : 'Toque para ver os lançamentos',
            onTap: (x['accounts'] as List? ?? const []).isEmpty || x['amount'] == null
                ? null
                : () => pushScreen(context, str(x['label']), LedgerLinesScreen(accounts: (x['accounts'] as List).cast<String>(), query: q)),
          );
      return [
        _PeriodBar(period: _period, date: _date, onChange: (p, d) => setState(() {
          _period = p;
          _date = d;
          _k = UniqueKey();
        })),
        Text('${r['label']}${r['closed'] == true ? ' · mês fechado (retrato do fechamento)' : ''}', style: const TextStyle(color: EngColors.muted)),
        if (hidden.isNotEmpty) Text('Ocultos pela sua permissão: ${hidden.join(', ')}', style: const TextStyle(color: EngColors.warning)),
        Wrap(spacing: 8, children: [
          if (me.can('reports.print'))
            OutlinedButton(onPressed: () => downloadAndSave(context, '/api/v1/reports/overview/export', query: {...q, 'format': 'pdf'},
                fallbackName: 'relatorio.pdf'), child: const Text('PDF')),
          if (me.can('reports.export')) ...[
            OutlinedButton(onPressed: () => downloadAndSave(context, '/api/v1/reports/overview/export', query: {...q, 'format': 'xlsx'},
                fallbackName: 'relatorio.xlsx'), child: const Text('Planilha')),
            OutlinedButton(onPressed: () => downloadAndSave(context, '/api/v1/reports/overview/export', query: {...q, 'format': 'csv'},
                fallbackName: 'relatorio.csv'), child: const Text('CSV')),
          ],
        ]),
        const SectionTitle('Resultado'),
        ...resultLines(r),
        const SectionTitle('Abrir a origem'),
        for (final x in items(r, 'drill')) line(x),
        const SectionTitle('Despesas'),
        for (final x in items(r, 'expenses')) line(x),
        if (r['formula'] != null) Text('Fórmula: ${r['formula']}', style: const TextStyle(color: EngColors.muted, fontSize: 12)),
      ];
    });
  }
}

/// F17 (UAT-02): o relatório do mês conferido com entregas, estoque, caixas e livro (mesmo endpoint do site).
/// Quem não vê custo/resultado recebe 403 do servidor e a tela mostra "sem permissão".
class PilotReconciliationScreen extends StatefulWidget {
  const PilotReconciliationScreen({super.key});
  @override
  State<PilotReconciliationScreen> createState() => _PilotReconciliationScreenState();
}

class _PilotReconciliationScreenState extends State<PilotReconciliationScreen> {
  String _date = todayIso();
  Key _k = UniqueKey();

  static String _value(String unit, Object? v) =>
      unit == 'BRL' ? formatMoney(strOrNull(v)) : unit == 'base' ? '${str(v).replaceAll('.', ',')} un. base' : str(v);

  @override
  Widget build(BuildContext context) {
    return JsonView(key: _k, load: (api) => api.getJson('/api/v1/reports/reconciliation', {'period': 'MONTH', 'date': _date}),
        builder: (context, r, reload) {
      final checks = items(r, 'checks');
      final divergent = checks.where((c) => c['status'] == 'DIVERGENT').length;
      final rep = (r['report'] as Map?)?.cast<String, dynamic>() ?? const {};
      return [
        _PeriodBar(period: 'MONTH', date: _date, onChange: (_, d) => setState(() {
          _date = d;
          _k = UniqueKey();
        })),
        Text(str(r['label']), style: const TextStyle(color: EngColors.muted)),
        Semantics(liveRegion: true, child: Text(
          r['status'] == 'OK' ? 'Tudo confere' : '$divergent divergência(s)',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18, color: r['status'] == 'OK' ? EngColors.green : EngColors.error),
        )),
        KV('Entregas', str(rep['fulfillments'])),
        KV('Pagamentos confirmados', str(rep['payments'])),
        KV('Caixas fechados', str(rep['cash_sessions_closed'])),
        KV('Receita líquida', formatMoney(strOrNull(rep['net_revenue']))),
        KV('CMV', formatMoney(strOrNull(rep['cogs']))),
        KV('Perdas', formatMoney(strOrNull(rep['losses']))),
        KV('Resultado', formatMoney(strOrNull(rep['profit'])), strong: true),
        const SectionTitle('Verificações'),
        for (final c in checks)
          RowCard(
            title: '${str(c['area'])} · ${str(c['label'])}',
            subtitle: 'Documentos ${_value(str(c['unit']), c['expected'])} · conferido com ${_value(str(c['unit']), c['actual'])}'
                ' · diferença ${_value(str(c['unit']), c['difference'])}\n${str(c['explanation'])}',
            trailing: c['status'] == 'OK' ? 'Confere' : c['status'] == 'ROUNDING' ? 'Arredondamento' : 'Divergente',
          ),
        Text(str(r['note']), style: const TextStyle(color: EngColors.muted, fontSize: 12)),
      ];
    });
  }
}

class LedgerLinesScreen extends StatelessWidget {
  const LedgerLinesScreen({super.key, required this.accounts, required this.query});
  final List<String> accounts;
  final Map<String, String?> query;
  @override
  Widget build(BuildContext context) => JsonView(
        load: (api) => api.getJson('/api/v1/reports/lines', {...query, 'accounts': accounts.join(',')}),
        builder: (context, d, reload) => [
          KV('Débitos', formatMoney(strOrNull(d['total_debit']))),
          KV('Créditos', formatMoney(strOrNull(d['total_credit']))),
          KV('Líquido', formatMoney(strOrNull(d['net'])), strong: true),
          const SectionTitle('Lançamentos'),
          if (items(d).isEmpty) const Text('Sem lançamentos.', style: TextStyle(color: EngColors.muted)),
          for (final l in items(d))
            RowCard(
              title: str(l['memo']),
              subtitle: '${brDate(l['entry_date'])} · ${l['created_by_name'] ?? ''}'
                  '${l['origin_type'] == null ? '' : ' · ${labelOf(entityLabels, str(l['origin_type']))}${l['origin_number'] == null ? '' : ' #${l['origin_number']}'}'}',
              trailing: l['debit'] != null && l['debit'] != '0.00' ? 'D ${formatMoney(strOrNull(l['debit']))}' : 'C ${formatMoney(strOrNull(l['credit']))}',
              onTap: () => openOrigin(context, strOrNull(l['origin_type'] ?? l['source_type']), strOrNull(l['origin_id'] ?? l['source_id'])),
            ),
        ],
      );
}

class CategoriesScreen extends StatelessWidget {
  const CategoriesScreen({super.key, this.header = const []});

  /// Itens fixos no topo da lista (cabeçalho da aba Relatórios quando a categoria é uma aba).
  final List<Widget> header;
  @override
  Widget build(BuildContext context) {
    final t = DateTime.parse(todayIso());
    final from = '${todayIso().substring(0, 8)}01';
    final n = DateTime(t.year, t.month + 1, 1);
    final to = '${n.year}-${n.month.toString().padLeft(2, '0')}-01';
    // Redesign v2 (desenho patrao-despesas): total do mês e cada categoria com as subcategorias do servidor
    // (`subcategories[].subcategory`). Categoria sem lançamento não aparece com valor inventado.
    return JsonView(load: (api) => api.getJson('/api/v1/reports/categories', {'from': from, 'to': to}), builder: (context, d, reload) {
      final subs = items(d, 'subcategories');
      final cats = items(d, 'categories');
      return [
        ...header,
        EngHeroCard(eyebrow: 'DESPESAS DO MÊS', label: '${brDate(d['from'])} até ${brDate(d['to'])} (exclusive)',
            value: d['total'] == null ? null : formatMoney(strOrNull(d['total'])), footer: 'Por competência, só despesas aprovadas'),
        const SectionTitle('Categorias e subcategorias'),
        if (cats.isEmpty) const EmptyState(title: 'Nenhuma despesa aprovada no mês'),
        for (final c in cats)
          RowCard(
            title: str(c['label']),
            subtitle: [
              for (final x in subs.where((x) => x['category'] == c['key']))
                '${x['subcategory']} ${formatMoney(strOrNull(x['amount']))} (${x['entries']})',
            ].join(' · '),
            trailing: formatMoney(strOrNull(c['amount'])),
            onTap: expenseCategories.containsKey(c['key'])
                ? () => pushScreen(context, 'Despesas: ${c['label']}', ExpensesScreen(initialCategory: str(c['key'])))
                : null,
          ),
      ];
    });
  }
}

class CustomerRankingScreen extends StatefulWidget {
  const CustomerRankingScreen({super.key});
  @override
  State<CustomerRankingScreen> createState() => _CustomerRankingScreenState();
}

class _CustomerRankingScreenState extends State<CustomerRankingScreen> {
  String _sort = 'net_revenue';
  @override
  Widget build(BuildContext context) => JsonView(
        key: ValueKey(_sort),
        load: (api) => api.getJson('/api/v1/reports/customers', {'period': 'MONTH', 'date': todayIso(), 'sort': _sort}),
        builder: (context, d, reload) => [
          DropdownButtonFormField<String>(initialValue: _sort, isExpanded: true, decoration: const InputDecoration(labelText: 'Ordenar por'),
              items: [for (final m in items(d, 'measures')) DropdownMenuItem(value: str(m['key']), child: Text(str(m['label'])))],
              onChanged: (v) => setState(() => _sort = v ?? 'net_revenue')),
          Text(str(d['note']), style: const TextStyle(color: EngColors.muted, fontSize: 12)),
          for (final c in items(d))
            RowCard(
              title: '${c['position']}. ${c['customer_name']}',
              subtitle: '${c['orders']} pedido(s) · qtd ${formatDecimal(strOrNull(c['quantity']))}'
                  '${c['margin_percent'] == null ? '' : ' · margem ${formatDecimal(strOrNull(c['margin_percent']))}%'}'
                  '${c['on_time_percent'] == null ? '' : ' · em dia ${formatDecimal(strOrNull(c['on_time_percent']))}%'}',
              trailing: formatMoney(strOrNull(c['net_revenue'])),
            ),
        ],
      );
}

const goalMetrics = {'NET_REVENUE': 'Receita líquida', 'SOLD_QUANTITY': 'Quantidade vendida', 'PROFIT': 'Lucro'};

class GoalsAdminScreen extends StatefulWidget {
  const GoalsAdminScreen({super.key});
  @override
  State<GoalsAdminScreen> createState() => _GoalsAdminScreenState();
}

/// Campos da meta (criar e editar rascunho).
List<FieldSpec> goalFields(J? g) => [
        FieldSpec('title', 'Título', required: true, initial: strOrNull(g?['title'])),
        FieldSpec('metric', 'Indicador', kind: FieldKind.select, required: true, options: goalMetrics, initial: strOrNull(g?['metric'])),
        FieldSpec('unit', 'Unidade (só quantidade)', kind: FieldKind.select, initial: strOrNull(g?['unit']),
            options: const {'DUZIA': 'Dúzia', 'UNIDADE': 'Unidade', 'FEIXE': 'Feixe', 'MACO': 'Maço', 'CAIXA': 'Caixa', 'SACO': 'Saco', 'KG': 'Kg'}),
        FieldSpec('period_kind', 'Período', kind: FieldKind.select, required: true, options: const {'WEEK': 'Semana', 'MONTH': 'Mês'},
            initial: strOrNull(g?['period_kind']) ?? 'MONTH'),
        FieldSpec('period_start', 'Início do período', kind: FieldKind.date, required: true, initial: strOrNull(g?['period_start'])),
        FieldSpec('target', 'Meta', kind: FieldKind.decimal, required: true, initial: strOrNull(g?['target'])),
        FieldSpec('notes', 'Observação', initial: strOrNull(g?['notes'])),
      ];

/// Valor da meta no formato da medida (quantidade sem R$).
String goalValue(J g, Object? v) => g['metric'] == 'SOLD_QUANTITY'
    ? '${trimDec(v)}${g['unit'] == null ? '' : ' ${unitLabel(str(g['unit']), '2')}'}'
    : formatMoney(strOrNull(v));

/// Situação do ritmo (GoalService.progress): mesmos códigos do servidor.
const goalStatusLabels = {'ON_PACE': 'No ritmo ou acima', 'BEHIND_PACE': 'Abaixo do esperado', 'ACHIEVED': 'Atingida',
  'MISSED': 'Não atingida', 'NOT_STARTED': 'Ainda não começou'};

/// Metas (redesign v2, desenho patrao-metas): a meta principal em destaque (% e "falta atingir"), as demais em cartões e
/// a evolução ao tocar. Realizado, falta, % e ritmo vêm prontos do servidor (mesmo cálculo do site); nada é recalculado.
class _GoalsAdminScreenState extends State<GoalsAdminScreen> {
  Key _k = UniqueKey();
  @override
  Widget build(BuildContext context) {
    final me = EngScope.of(context).me;
    final t = DateTime.parse(todayIso());
    final from = DateTime(t.year, t.month - 1, 1);
    final to = DateTime(t.year, t.month + 2, 1);
    String iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-01';
    return Scaffold(
      floatingActionButton: me.can('goals.create')
          ? FloatingActionButton.extended(
              icon: const EngIcon('plus', color: EngColors.onPrimary),
              label: const Text('Criar meta'),
              onPressed: () async {
                final r = await openForm(context, title: 'Criar meta', fields: goalFields(null), review: true,
                    intro: 'A meta começa como rascunho; ative para ela valer no Início e nos relatórios.',
                    submit: (api, v, key) => api.sendJson('POST', '/api/v1/goals', v));
                if (r != null) setState(() => _k = UniqueKey());
              })
          : null,
      body: EngReadableWidth(child: JsonView(key: _k, load: (api) => api.getJson('/api/v1/goals', {'from': iso(from), 'to': iso(to)}),
          builder: (context, d, reload) {
        final all = items(d);
        final today = todayIso();
        bool current(J g) => str(g['period_start']).compareTo(today) <= 0 && str(g['period_end']).compareTo(today) >= 0;
        final active = all.where((g) => g['state'] == 'ACTIVE').toList();
        final main = active.where((g) => current(g) && g['metric'] == 'NET_REVENUE').firstOrNull ??
            active.where(current).firstOrNull;
        final others = [for (final g in all) if (!identical(g, main) && g['state'] != 'CANCELLED') g];
        final cancelled = all.where((g) => g['state'] == 'CANCELLED').length;
        Future<void> open(J g) async {
          await pushScreen(context, str(g['title']), GoalDetailScreen(id: str(g['id'])));
          reload();
        }

        return [
          if (main == null)
            const EngNoticeCard(title: 'Nenhuma meta ativa agora', message: 'Crie uma meta e ative para acompanhar o realizado.')
          else
            Builder(builder: (context) {
              final pr = (main['progress'] as J?) ?? const <String, dynamic>{};
              final pct = double.tryParse(str(pr['percent']));
              return InkWell(
                borderRadius: BorderRadius.circular(EngSize.radiusHero),
                onTap: () => open(main),
                child: EngHeroCard(
                  eyebrow: '${str(main['metric_label']).toUpperCase()} · ${str(main['period_label']).toUpperCase()}',
                  label: str(main['title']),
                  value: pct == null ? null : '${formatDecimal(strOrNull(pr['percent']))}%',
                  progress: pct == null ? null : (pct / 100).clamp(0, 1).toDouble(),
                  footer: '${goalValue(main, pr['realized'])} de ${goalValue(main, main['target'])} · '
                      'falta atingir ${goalValue(main, pr['remaining'])}',
                ),
              );
            }),
          const SizedBox(height: 12),
          if (others.isNotEmpty) const SectionTitle('Outras metas do período'),
          for (final g in others)
            Builder(builder: (context) {
              final pr = (g['progress'] as J?) ?? const <String, dynamic>{};
              return EngNavCard(
                icon: 'target',
                pill: labelOf(const {'DRAFT': 'RASCUNHO', 'ACTIVE': 'ATIVA'}, str(g['state'])),
                title: str(g['title']),
                subtitle: '${g['metric_label']} · ${g['period_label']}',
                detail: g['state'] == 'ACTIVE' && pr['percent'] != null
                    ? '${formatDecimal(strOrNull(pr['percent']))}% · ${goalValue(g, pr['realized'])} de ${goalValue(g, g['target'])}'
                    : 'Meta ${goalValue(g, g['target'])}',
                onTap: () => open(g),
              );
            }),
          if (all.isEmpty) const EmptyState(title: 'Nenhuma meta no período'),
          if (cancelled > 0)
            Text('$cancelled meta(s) cancelada(s) no período: motivo e autor no detalhe de cada uma no site.',
                style: const TextStyle(color: EngColors.muted, fontSize: 12)),
          const SizedBox(height: 72),
        ];
      })),
    );
  }
}

/// Detalhe da meta: evolução (realizado, esperado até hoje, falta, dias), situação, fórmula e trilha; editar e ativar
/// enquanto rascunho; cancelar com motivo.
class GoalDetailScreen extends StatelessWidget {
  const GoalDetailScreen({super.key, required this.id});
  final String id;
  @override
  Widget build(BuildContext context) {
    final me = EngScope.of(context).me;
    return JsonView(load: (api) => api.getJson('/api/v1/goals/$id'), builder: (context, g, reload) {
      final pr = (g['progress'] as J?) ?? const <String, dynamic>{};
      final fields = goalFields(g);
      return [
        Text('${g['metric_label']} · ${g['period_label']}', style: const TextStyle(color: EngColors.muted)),
        KV('Situação', labelOf(const {'DRAFT': 'Rascunho', 'ACTIVE': 'Ativa', 'CANCELLED': 'Cancelada'}, str(g['state']))),
        KV('Meta', goalValue(g, g['target']), strong: true),
        if (g['state'] == 'ACTIVE') ...[
          const SectionTitle('Evolução da meta'),
          KV('Realizado', goalValue(g, pr['realized']), strong: true),
          if (pr['expected_by_now'] != null) KV('Esperado até hoje', goalValue(g, pr['expected_by_now'])),
          KV('Falta atingir', goalValue(g, pr['remaining'])),
          if (pr['percent'] != null) KV('Atingido', '${formatDecimal(strOrNull(pr['percent']))}%'),
          KV('Dias', '${pr['days_elapsed']} de ${pr['days_total']}'),
          if (pr['status'] != null) KV('Ritmo', labelOf(goalStatusLabels, str(pr['status']))),
          if (pr['formula'] != null) Text(str(pr['formula']), style: const TextStyle(color: EngColors.muted, fontSize: 12)),
        ],
        if (g['notes'] != null) KV('Observação', str(g['notes'])),
        if (g['cancel_reason'] != null) KV('Motivo do cancelamento', str(g['cancel_reason'])),
        const SectionTitle('Trilha'),
        if (g['created_by_name'] != null) KV('Criada', '${g['created_by_name']} · ${brDateTime(g['created_at'])}'),
        if (g['activated_by_name'] != null) KV('Ativada', '${g['activated_by_name']} · ${brDateTime(g['activated_at'])}'),
        if (g['cancelled_by_name'] != null) KV('Cancelada', '${g['cancelled_by_name']} · ${brDateTime(g['cancelled_at'])}'),
        const SizedBox(height: 12),
        if (g['state'] == 'DRAFT' && me.can('goals.create'))
          FilledButton(onPressed: () async {
            if (await runCommand(context, (api) => api.sendJson('POST', '/api/v1/goals/${g['id']}/activation', null, ifMatch: g['version']),
                ok: 'Meta ativada.') != null) {
              reload();
            }
          }, child: const Text('Ativar meta')),
        if (g['state'] == 'DRAFT' && me.can('goals.edit_draft'))
          OutlinedButton(onPressed: () async {
            final r = await openForm(context, title: 'Editar meta', fields: fields, review: true,
                submit: (api, v, key) => api.sendJson('PUT', '/api/v1/goals/${g['id']}', v, ifMatch: g['version']));
            if (r != null) reload();
          }, child: const Text('Editar meta')),
        if (g['state'] != 'CANCELLED' && me.can('goals.create'))
          OutlinedButton(onPressed: () async {
            final why = await askText(context, title: 'Cancelar meta', action: 'Cancelar meta');
            if (why == null || !context.mounted) return;
            if (await runCommand(context, (api) => api.sendJson('POST', '/api/v1/goals/${g['id']}/cancellation', {'reason': why},
                ifMatch: g['version']), ok: 'Meta cancelada.') != null) {
              reload();
            }
          }, child: const Text('Cancelar meta')),
      ];
    });
  }
}

/// Soma exata em centavos de valores decimais em texto ("1234.50"); nulo se algum não for número.
BigInt? sumCents(Iterable<Object?> values) {
  var t = BigInt.zero;
  for (final v in values) {
    final m = RegExp(r'^(-?)(\d+)(?:\.(\d{1,2}))?$').firstMatch(str(v).trim());
    if (m == null) return null;
    final c = BigInt.parse(m.group(2)!) * BigInt.from(100) + BigInt.parse((m.group(3) ?? '').padRight(2, '0'));
    t += m.group(1) == '-' ? -c : c;
  }
  return t;
}

/// Exportar relatório (redesign v2, desenho patrao-exportar): período, unidade e formato; "Gerar prévia" mostra os
/// mesmos totais e categorias que vão no arquivo (do servidor) e confere a soma das categorias com o total de despesas
/// antes de baixar. O arquivo sempre leva todas as categorias e subcategorias (o servidor não filtra por categoria).
class ExportReportScreen extends StatefulWidget {
  const ExportReportScreen({super.key});
  @override
  State<ExportReportScreen> createState() => _ExportReportScreenState();
}

class _ExportReportScreenState extends State<ExportReportScreen> {
  String _period = 'THIS';
  String? _branch;
  String? _format;
  J? _preview;
  ApiException? _error;
  bool _busy = false;

  Map<String, String?> get _query {
    final t = DateTime.parse(todayIso());
    final d = _period == 'THIS' ? t : DateTime(t.year, t.month - 1, 1);
    return {'period': 'MONTH', 'date': isoDate(d), 'branch_id': _branch};
  }

  Future<void> _gen() async {
    setState(() {
      _busy = true;
      _error = null;
      _preview = null;
    });
    try {
      final r = await EngScope.of(context).api.getJson('/api/v1/reports/overview', _query);
      if (mounted) setState(() => _preview = r);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = EngScope.of(context).me;
    final formats = {
      if (me.can('reports.print')) 'pdf': 'PDF',
      if (me.can('reports.export')) 'xlsx': 'Planilha (XLSX)',
      if (me.can('reports.export')) 'csv': 'CSV',
    };
    _format ??= formats.keys.firstOrNull;
    return JsonView(load: (api) => api.getJson('/api/v1/branches'), builder: (context, b, reload) {
      final branches = {for (final x in items(b)) if (x['status'] != 'INACTIVE') str(x['id']): str(x['name'])};
      final p = _preview;
      return [
        const Text('Preencha. Depois confira a prévia antes de baixar.', style: TextStyle(color: EngColors.muted)),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _period,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Período *'),
          items: const [DropdownMenuItem(value: 'THIS', child: Text('Mês atual')), DropdownMenuItem(value: 'LAST', child: Text('Mês anterior'))],
          onChanged: (v) => setState(() {
            _period = v ?? 'THIS';
            _preview = null;
          }),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String?>(
          initialValue: _branch,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Unidade'),
          items: [
            const DropdownMenuItem(value: null, child: Text('Empresa toda')),
            for (final e in branches.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: (v) => setState(() {
            _branch = v;
            _preview = null;
          }),
        ),
        const SizedBox(height: 12),
        if (formats.isEmpty)
          const EngNoticeCard(title: 'Sem permissão para exportar', message: 'Peça ao dono a permissão de exportar ou imprimir relatórios.')
        else
          DropdownButtonFormField<String>(
            initialValue: _format,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Formato PDF ou planilha *'),
            items: [for (final e in formats.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => _format = v),
          ),
        const SizedBox(height: 8),
        const KV('Categorias', 'Todas, com subcategorias (o arquivo sempre leva o detalhamento)'),
        const SizedBox(height: 12),
        OutlinedButton(onPressed: _busy || formats.isEmpty ? null : _gen, child: Text(_busy ? 'Gerando…' : 'Gerar prévia')),
        if (_error != null)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!.isNetwork ? 'Sem conexão. Nada foi gerado.' : _error!.message,
              style: const TextStyle(color: EngColors.error))),
        if (p != null) ...[
          const SectionTitle('Prévia'),
          Builder(builder: (context) {
            final res = (p['result'] as J?) ?? const <String, dynamic>{};
            final hidden = (p['hidden'] as List? ?? const []).cast<String>();
            String m(String k) => hidden.contains(k) ? 'oculto' : (res[k] == null ? 'a consultar' : formatMoney(strOrNull(res[k])));
            final cats = [for (final c in (p['expenses'] as List? ?? const [])) c as J];
            final sum = sumCents(cats.map((c) => c['amount']));
            final total = sumCents([res['expenses_total']]);
            final ok = sum != null && total != null && sum == total;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              KV('Período', '${str(p['label'])}${p['branch_name'] == null ? ' · empresa toda' : ' · ${p['branch_name']}'}'),
              KV('Receita líquida', m('net_revenue')),
              KV('CMV', m('cogs')),
              KV('Despesas', m('expenses_total')),
              KV('Perdas', m('losses')),
              KV('Resultado', m('profit'), strong: true),
              if (p['formula'] != null) Text(str(p['formula']), style: const TextStyle(color: EngColors.muted, fontSize: 12)),
              const SectionTitle('Despesas por categoria'),
              for (final c in cats) KV(str(c['label']), formatMoney(strOrNull(c['amount']))),
              if (cats.isEmpty) const Text('Nenhuma despesa no período.', style: TextStyle(color: EngColors.muted)),
              if (cats.isNotEmpty)
                Padding(padding: const EdgeInsets.only(top: 6), child: Text(
                    ok ? 'Confere: a soma das categorias é igual ao total de despesas.'
                        : 'Atenção: a soma das categorias não bate com o total de despesas. Confira antes de enviar o arquivo.',
                    style: TextStyle(color: ok ? EngColors.green : EngColors.error, fontWeight: FontWeight.w600))),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _format == null ? null : () => downloadAndSave(context, '/api/v1/reports/overview/export',
                    query: {'format': _format, ..._query}, fallbackName: 'resultado.$_format'),
                child: Text('Exportar arquivo (${formats[_format] ?? ''})'),
              ),
            ]);
          }),
        ],
      ];
    });
  }
}

/// P12 — busca geral: pedidos, viagens, veículos, clientes, fornecedores e produtos que a permissão deixa ver.
class OwnerSearchScreen extends StatefulWidget {
  const OwnerSearchScreen({super.key});
  @override
  State<OwnerSearchScreen> createState() => _OwnerSearchScreenState();
}

class _OwnerSearchScreenState extends State<OwnerSearchScreen> {
  final _q = TextEditingController();
  String _query = '';
  @override
  Widget build(BuildContext context) => Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 0), child: TextField(controller: _q, autofocus: true,
            decoration: const InputDecoration(labelText: 'Buscar número, cliente, placa, produto…'),
            onSubmitted: (v) => setState(() => _query = v.trim()))),
        Expanded(child: _query.length < 2
            ? const Center(child: Text('Digite ao menos 2 caracteres.', style: TextStyle(color: EngColors.muted)))
            : JsonView(key: ValueKey(_query), load: (api) => api.getJson('/api/v1/search', {'q': _query}), builder: (context, d, reload) => [
                Text('Procurado em: ${(d['searched'] as List? ?? const []).map((e) => labelOf(entityLabels, '$e')).join(', ')}',
                    style: const TextStyle(color: EngColors.muted, fontSize: 12)),
                if (items(d).isEmpty) const EmptyState(title: 'Nada encontrado'),
                for (final i in items(d))
                  RowCard(title: str(i['title']), subtitle: '${labelOf(entityLabels, str(i['type']))}${i['subtitle'] == null ? '' : ' · ${i['subtitle']}'}',
                      onTap: () => openOrigin(context, str(i['type']), str(i['id']))),
              ])),
      ]);
}

/// P02 — Início do dono (desenho escuro "Olá, patrão."): receita do mês com a meta ativa, despesas e resultado,
/// CMV e perdas (prontos do servidor, objeto `result`), decisões pendentes, acesso rápido e os últimos movimentos.
/// Sem `reports.view` nada numérico aparece (nenhum número de exemplo); valor oculto pela permissão aparece "oculto".
class OwnerHomeScreen extends StatelessWidget {
  const OwnerHomeScreen({super.key, required this.openApprovals});
  final VoidCallback openApprovals;
  @override
  Widget build(BuildContext context) {
    final me = EngScope.of(context).me;
    final today = todayIso();
    return JsonView(live: true, load: (api) async => {
          'ap': await api.getJson('/api/v1/approvals'),
          if (me.can('reports.view')) 'r': await api.getJson('/api/v1/reports/overview', {'period': 'MONTH', 'date': today}),
          if (me.can('goals.view')) 'g': await api.getJson('/api/v1/goals', {'from': '${today.substring(0, 8)}01', 'to': _nextMonth(today)}),
          // Movimentos recentes são complemento: se falharem, o Início continua e a seção some.
          if (me.can('audit.view')) 'ev': await api.getJson('/api/v1/audit-events', {'limit': '3', 'result': 'SUCCESS'})
              .then<J?>((v) => v, onError: (Object _) => null),
          // ADR-049: o patrão também é avisado do rodízio dos carros da frota.
          if (me.can('vehicles.view'))
            'vh': await api.vehicles().then<List<VehicleInfo>?>((v) => v, onError: (Object _) => null),
        }, builder: (context, d, reload) {
      final rodizio = [
        for (final v in (d['vh'] as List<VehicleInfo>?) ?? const <VehicleInfo>[])
          if (v.status == 'ACTIVE' && inRodizio(v.plate, todaySaoPaulo())) v,
      ];
      final ap = d['ap'] as J;
      final pending = items(ap).length;
      final r = d['r'] as J?;
      final res = (r?['result'] as J?) ?? const <String, dynamic>{};
      final hidden = (r?['hidden'] as List? ?? const []).cast<String>();
      String? money(String k) => hidden.contains(k) ? 'oculto' : (res[k] == null ? null : formatMoney(strOrNull(res[k])));
      final goals = d['g'] == null ? const <J>[] : items(d['g'] as J).where((g) => g['state'] == 'ACTIVE').toList();
      final goal = goals.where((g) => g['metric'] == 'NET_REVENUE').firstOrNull ?? goals.firstOrNull;
      final percent = double.tryParse(str((goal?['progress'] as J?)?['percent']));
      final profit = strOrNull(res['profit']);
      final loss = profit != null && profit.startsWith('-');
      final events = d['ev'] == null ? const <J>[] : items(d['ev'] as J);
      final quick = <(String, String, Color, Widget)>[
        if (me.can('orders.pickup.view') || me.can('orders.delivery.view'))
          ('order', 'Pedidos', EngColors.green, const OwnerOrdersScreen()),
        if (me.can('trips.view')) ('truck', 'Entregas', EngColors.cyan, const OwnerTripsScreen()),
        ('tax', 'Contador', EngColors.warning, const OwnerSectorScreen(sector: 'ACCOUNTING')),
      ];
      return [
        EngPageHeader(
          eyebrow: 'VISÃO DO PROPRIETÁRIO',
          title: 'Olá, patrão.',
          subtitle: 'O essencial da sua empresa.',
          trailing: _MonthChip(label: _shortMonth(today)),
        ),
        if (r != null) ...[
          EngHeroCard(
            label: 'Receita líquida do mês',
            value: money('net_revenue'),
            progress: percent == null ? null : percent / 100,
            footer: goal == null
                ? 'Sem meta ativa no mês'
                : percent == null
                    ? 'Meta: ${goal['title']} · sem dado de progresso'
                    : '${formatDecimal(strOrNull((goal['progress'] as J)['percent']))}% de ${goal['metric'] == 'SOLD_QUANTITY' ? formatDecimal(strOrNull(goal['target'])) : formatMoney(strOrNull(goal['target']))} · ${goal['title']}',
          ),
          const SizedBox(height: 12),
          EngStatGrid(children: [
            EngStatTile(label: 'Despesas', icon: 'wallet', value: money('expenses_total'), footer: 'Ver composição',
                onTap: () => pushScreen(context, 'Despesas por categoria', const CategoriesScreen())),
            EngStatTile(label: 'Resultado do mês', icon: 'report', value: money('profit'), tint: true,
                footer: profit == null ? null : (loss ? 'Prejuízo no período' : 'Lucro no período'),
                valueColor: profit == null ? null : (loss ? EngColors.error : EngColors.green)),
            EngStatTile(label: 'CMV', icon: 'box', value: money('cogs')),
            EngStatTile(label: 'Perdas', icon: 'loss', value: money('losses')),
          ]),
          if (hidden.isNotEmpty)
            const Padding(padding: EdgeInsets.only(top: 8),
                child: Text('Alguns valores ocultos pela sua permissão.', style: TextStyle(color: EngColors.warning))),
        ] else
          const Text('Indicadores financeiros dependem da permissão de relatórios. Nenhum número de exemplo é exibido.',
              style: TextStyle(color: EngColors.muted)),
        const SizedBox(height: 12),
        for (final v in rodizio)
          EngNoticeCard(attention: true, title: 'Rodízio hoje: ${v.model} ${v.plate}', message: rodizioMessage(v.plate)),
        EngNoticeCard(
          attention: pending > 0,
          title: pending == 0 ? 'Nada esperando sua decisão' : 'Decisões esperando você',
          message: pending == 0 ? 'Aprovar não paga: pagamento é outra etapa.' : 'Revise antes de aprovar · aprovar não paga',
          count: pending == 0 ? null : pending,
          onTap: openApprovals,
        ),
        const EngGroupTitle('Acesso rápido'),
        Row(children: [
          for (final (i, (icon, label, color, screen)) in quick.indexed) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(child: EngQuickAction(icon: icon, label: label, color: color,
                onTap: () => pushScreen(context, label == 'Contador' ? 'Contabilidade' : label, screen))),
          ],
        ]),
        if (d['ev'] != null) ...[
          EngGroupTitle('O que aconteceu', trailing: TextButton(
            onPressed: () => pushScreen(context, 'Histórico', const HistoryScreen()),
            child: const Text('Ver histórico', style: TextStyle(fontSize: 12)),
          )),
          if (events.isEmpty)
            const Text('Nenhum movimento ainda.', style: TextStyle(color: EngColors.muted))
          else
            for (final (i, e) in events.indexed)
              EngActivityRow(
                icon: _appIcon(str(e['client_id'])).$1,
                color: _appIcon(str(e['client_id'])).$2,
                title: labelOf(auditActionLabels, str(e['action'])),
                subtitle: str(e['actor_name']).isEmpty ? 'Sistema' : str(e['actor_name']),
                when: _dayMonth(e['occurred_at']),
                divider: i < events.length - 1,
                onTap: () => openOrigin(context, strOrNull(e['entity_type']), strOrNull(e['entity_id'])),
              ),
        ],
        if (r != null) ...[
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: () {
              if (!EngTabs.open(context, 'relatorios')) pushScreen(context, 'Relatórios', const OwnerReportsHub());
            },
            child: const Text('Ver relatórios'),
          ),
        ],
      ];
    });
  }
}

/// Mês do painel (o servidor calcula o mês corrente de São Paulo).
class _MonthChip extends StatelessWidget {
  const _MonthChip({required this.label});
  final String label;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: EngColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: EngColors.border),
        ),
        child: Text(label, style: const TextStyle(fontSize: 12, color: EngColors.text)),
      );
}

const _months = ['jan', 'fev', 'mar', 'abr', 'mai', 'jun', 'jul', 'ago', 'set', 'out', 'nov', 'dez'];

String _shortMonth(String iso) {
  final t = DateTime.parse(iso);
  final m = _months[t.month - 1];
  return '${m[0].toUpperCase()}${m.substring(1)} ${t.year}';
}

/// "17 nov" no horário de São Paulo (UTC−3, sem horário de verão desde 2019).
String _dayMonth(Object? iso) {
  final t = DateTime.tryParse(str(iso));
  if (t == null) return brDate(iso);
  final sp = t.isUtc || str(iso).endsWith('Z') || str(iso).contains('+') ? t.toUtc().subtract(const Duration(hours: 3)) : t;
  return '${sp.day} ${_months[sp.month - 1]}';
}

/// Ícone e cor do app de origem do movimento.
(String, Color) _appIcon(String clientId) => switch (clientId) {
      'engenheiro-entregas' => ('truck', EngColors.cyan),
      'engenheiro-retirada' => ('box', EngColors.green),
      'engenheiro-contabil' => ('tax', EngColors.warning),
      _ => ('history', EngColors.violet),
    };

const _resultLabels = [
  ('net_revenue', 'Vendas (receita líquida)'), ('cogs', 'CMV'), ('expenses_total', 'Despesas'), ('losses', 'Perdas'), ('profit', 'Lucro'),
];

/// Resultado do período como o servidor calculou (objeto `result`); valor oculto pela permissão aparece como "oculto".
List<Widget> resultLines(J r) {
  final res = (r['result'] as J?) ?? const {};
  final hidden = (r['hidden'] as List? ?? const []).cast<String>();
  return [
    for (final (k, label) in _resultLabels)
      if (res.containsKey(k) || hidden.contains(k))
        KV(label, res[k] == null ? 'oculto' : formatMoney(strOrNull(res[k])), strong: k == 'profit'),
    if (res['margin_percent'] != null) KV('Margem', '${formatDecimal(strOrNull(res['margin_percent']))}%'),
  ];
}

String _nextMonth(String today) {
  final t = DateTime.parse(today);
  final n = DateTime(t.year, t.month + 1, 1);
  return '${n.year}-${n.month.toString().padLeft(2, '0')}-01';
}
