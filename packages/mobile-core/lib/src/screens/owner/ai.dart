import 'package:engenheiro_api/engenheiro_api.dart';
import 'package:engenheiro_design/engenheiro_design.dart';
import 'package:material_ui/material_ui.dart';
import '../../labels.dart' show formatDecimal;
import '../../scope.dart';
import '../accounting_screens.dart' show AccountingDocumentsScreen;
import '../reports_screens.dart' show ReportsScreen, isoDate, todaySaoPaulo;
import 'finance.dart' show OwnerPayrollScreen, OwnerTaxesScreen, PayablesScreen, ReceivablesScreen;
import 'kit.dart';
import 'operation.dart' show OwnerOrdersScreen, OwnerStockScreen, OwnerVehicleScreen;
import 'reports.dart' show CategoriesScreen, CustomerRankingScreen, GoalsAdminScreen;

/// F15/ADR-034 — IA da gestão no app Patrão, em forma de conversa: a mesma do site (mesmo endpoint, mesmas regras).
/// Com chave de IA ativa responde a IA externa; sem ela, o assistente interno do sistema (mesmas consultas e
/// permissões, sem custo). O dono configura provedor, chave e orçamento em "Configurar IA"; a chave vai só no envio
/// e nunca volta para o app (só os 4 últimos caracteres).
class OwnerAiScreen extends StatefulWidget {
  const OwnerAiScreen({super.key});
  @override
  State<OwnerAiScreen> createState() => _OwnerAiScreenState();
}

const aiStateLabels = {
  'RUNNING': 'Em andamento',
  'ANSWERED': 'Respondida',
  'FAILED': 'Falhou',
  'REFUSED': 'Recusada pelo provedor',
  'LIMIT_REACHED': 'Etapas demais',
};
const aiProviderLabels = {'deepseek': 'DeepSeek', 'anthropic': 'Claude (Anthropic)', 'teste': 'Teste'};
/// Sugestões do desenho (patrao-ia) primeiro; todas entendidas pelo assistente interno (InternalAssistant da API).
const aiSuggestions = [
  'Como está a empresa?', 'Quem está devendo?', 'O que está esperando aprovação?', 'Quanto tem em estoque hoje?',
  'Qual foi o resultado do mês?', 'Quais foram os maiores gastos do mês?', 'Pedidos em aberto',
  'Produto mais vendido do mês', 'O que vence esta semana?', 'Como faço para dar desconto?',
];

class _OwnerAiScreenState extends State<OwnerAiScreen> {
  J? _status;
  List<J> _history = const [];
  final List<J> _chat = [];
  ApiException? _error;
  bool _busy = false;
  bool _started = false;
  bool _internalOnly = false;
  final _question = TextEditingController();
  late DateTime _from;
  late DateTime _to; // inclusivo

  @override
  void initState() {
    super.initState();
    final t = todaySaoPaulo();
    _from = DateTime(t.year, t.month, 1);
    _to = DateTime(t.year, t.month + 1, 0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  @override
  void dispose() {
    _question.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final api = EngScope.of(context).api;
    setState(() => _error = null);
    try {
      final s = await api.getJson('/api/v1/ai/status');
      final h = await api.getJson('/api/v1/ai/questions');
      if (mounted) setState(() { _status = s; _history = items(h); });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _ask() async {
    final q = _question.text.trim();
    if (q.isEmpty) return;
    setState(() => _busy = true);
    final r = await runCommand(context, (api) => api.sendJson('POST', '/api/v1/ai/questions',
        {'question': q, 'from': isoDate(_from), 'to': isoDate(_to), 'mode': _internalOnly ? 'interno' : 'auto'}));
    if (!mounted) return;
    setState(() { _busy = false; if (r != null) { _chat.add(r); _question.clear(); } });
    if (r != null) _load();
  }

  Future<void> _pickPeriod() async {
    final r = await showDateRangePicker(context: context, firstDate: DateTime(2020), lastDate: DateTime(2100),
        initialDateRange: DateTimeRange(start: _from, end: _to));
    if (r != null) setState(() { _from = r.start; _to = r.end; });
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return _error!.isForbidden
          ? const ForbiddenStateView()
          : ErrorStateView(message: _error!.message, requestId: _error!.requestId, offline: _error!.isNetwork, onRetry: _load);
    }
    final s = _status;
    if (s == null) return const LoadingState();
    final external = str(s['answers_with']) == 'IA_EXTERNA';
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.all(16), physics: const AlwaysScrollableScrollPhysics(), children: [
        Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 4, children: [
          const Text('ASSISTENTE DA GESTÃO',
              style: TextStyle(color: EngColors.muted, fontSize: 11, letterSpacing: 1.2, fontWeight: FontWeight.w600)),
          Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, children: [
            EngPill(external ? 'IA ativa' : 'Assistente interno', color: external ? EngColors.green : EngColors.warning,
                background: (external ? EngColors.green : EngColors.warning).withValues(alpha: 0.14)),
            if (s['can_configure'] == true)
              TextButton(
                  onPressed: () async {
                    await pushScreen(context, 'Configurar IA', const AiSettingsScreen());
                    _load();
                  },
                  child: const Text('Configurar IA', style: TextStyle(fontSize: 12))),
          ]),
        ]),
        if (_chat.isEmpty) ...[
          const SizedBox(height: 20),
          const Center(child: EngIconBadge('ai', size: 64)),
          const SizedBox(height: 16),
          Semantics(header: true, child: const Text('O que vamos\nentender hoje?', textAlign: TextAlign.center,
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.w600, height: 1.15))),
          const SizedBox(height: 8),
          const Text('Pergunte sobre os números\nda sua distribuidora.', textAlign: TextAlign.center,
              style: TextStyle(color: EngColors.muted, fontSize: 13)),
          const SizedBox(height: 20),
          LayoutBuilder(builder: (context, c) {
            final cols = c.maxWidth < 300 ? 1 : 2;
            final w = (c.maxWidth - 10 * (cols - 1)) / cols;
            const icons = ['report', 'wallet', 'approve', 'inventory'];
            return Wrap(spacing: 10, runSpacing: 10, children: [
              for (final (i, x) in aiSuggestions.take(4).indexed)
                SizedBox(width: w, child: _SuggestionTile(icon: icons[i], text: x, onTap: () => setState(() => _question.text = x))),
            ]);
          }),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final x in aiSuggestions.skip(4))
              ActionChip(label: Text(x), onPressed: () => setState(() => _question.text = x)),
          ]),
        ],
        for (final q in _chat) AiAnswerCard(q: q),
        const SizedBox(height: 10),
        Material(
          color: EngColors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(EngSize.radiusControl + 2),
              side: const BorderSide(color: EngColors.border)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
            child: Row(children: [
              const EngIcon('clock', size: 16, color: EngColors.muted),
              const SizedBox(width: 10),
              Expanded(child: Text('${brDate(isoDate(_from))} a ${brDate(isoDate(_to))}', style: const TextStyle(fontSize: 13))),
              TextButton(onPressed: _pickPeriod, child: const Text('Mudar período', style: TextStyle(fontSize: 12))),
            ]),
          ),
        ),
        const SizedBox(height: 10),
        TextField(controller: _question, minLines: 2, maxLines: 5, maxLength: 2000, onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Pergunte sobre sua empresa…',
              hintStyle: const TextStyle(color: EngColors.muted, fontSize: 14),
              suffixIcon: Padding(
                padding: const EdgeInsets.all(6),
                child: IconButton.filled(
                  tooltip: 'Enviar pergunta',
                  onPressed: _busy || _question.text.trim().isEmpty ? null : _ask,
                  style: IconButton.styleFrom(backgroundColor: EngColors.green, foregroundColor: EngColors.onPrimary,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                  icon: _busy
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: EngColors.onPrimary))
                      : const Icon(Icons.arrow_upward, size: 20),
                ),
              ),
            )),
        if (external)
          SwitchListTile(contentPadding: EdgeInsets.zero, value: _internalOnly, onChanged: (v) => setState(() => _internalOnly = v),
              title: const Text('Usar só o assistente interno (sem custo)')),
        const Text('Só consulta, com o que você pode ver. Não paga, não emite nota, não altera estoque nem acessos.',
            textAlign: TextAlign.center, style: TextStyle(color: EngColors.muted, fontSize: 11)),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(external ? 'IA ativa — ${aiProviderLabels[s['provider']] ?? s['provider']}' : 'Assistente interno ativo (sem IA externa)',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: external ? EngColors.green : EngColors.warning)),
            Text(str(s['message']), style: const TextStyle(color: EngColors.muted, fontSize: 12)),
          ])),
        ]),
        if (s['provider'] != null)
          Text('${s['model'] == null ? '' : 'Modelo ${s['model']} · '}Orçamento US\$ ${s['budget_usd']} · gasto US\$ ${s['spent_usd']}'
              ' · perguntas à IA hoje ${s['used_today']} de ${s['daily_limit']}', style: const TextStyle(color: EngColors.muted, fontSize: 12)),
        const EngGroupTitle('Minhas perguntas'),
        if (_history.isEmpty) const Text('Nenhuma pergunta ainda.', style: TextStyle(color: EngColors.muted)),
        for (final q in _history)
          RowCard(title: str(q['question']),
              subtitle: '${brDateTime(q['created_at'])} · ${labelOfState(q['state'])} · '
                  '${q['provider'] == 'interno' ? 'assistente interno' : 'IA'}',
              onTap: () => setState(() { if (!_chat.any((x) => x['id'] == q['id'])) _chat.add(q); })),
      ]),
    );
  }
}

/// Sugestão em cartão (grade 2×2 da IA): ícone e a pergunta.
class _SuggestionTile extends StatelessWidget {
  const _SuggestionTile({required this.icon, required this.text, required this.onTap});
  final String icon;
  final String text;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
        color: EngColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(EngSize.radiusControl + 2),
            side: const BorderSide(color: EngColors.border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 96),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                EngIcon(icon, size: 18, color: EngColors.green),
                const SizedBox(height: 12),
                Text(text, style: const TextStyle(fontSize: 13, height: 1.3)),
              ]),
            ),
          ),
        ),
      );
}

/// ADR-034 — só o dono: provedor, chave (testada antes de salvar, nunca mostrada de volta) e orçamento mensal.
class AiSettingsScreen extends StatefulWidget {
  const AiSettingsScreen({super.key});
  @override
  State<AiSettingsScreen> createState() => _AiSettingsScreenState();
}

class _AiSettingsScreenState extends State<AiSettingsScreen> {
  J? _s;
  ApiException? _error;
  String? _provider;
  bool _busy = false;
  String? _saved;
  final _key = TextEditingController();
  final _budget = TextEditingController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_s == null && _error == null) _load();
  }

  @override
  void dispose() {
    _key.dispose();
    _budget.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final s = await EngScope.of(context).api.getJson('/api/v1/ai/settings');
      if (mounted) {
        setState(() {
          _s = s;
          _provider ??= str(s['provider']);
          if (_budget.text.isEmpty) _budget.text = str(s['budget_usd']);
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _run(Future<J> Function(ApiClient api) fn, String ok) async {
    setState(() { _busy = true; _saved = null; });
    final r = await runCommand(context, fn);
    if (!mounted) return;
    setState(() { _busy = false; if (r != null) { _s = r; _saved = ok; _key.clear(); } });
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return _error!.isForbidden
          ? const ForbiddenStateView()
          : ErrorStateView(message: _error!.message, requestId: _error!.requestId, onRetry: _load);
    }
    final s = _s;
    if (s == null) return const LoadingState();
    final keySet = s['key_set'] == true;
    final canStore = s['can_store'] == true;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(keySet ? 'Chave atual: •••• ${s['key_hint']} (cadastrada no sistema)'
          : s['key_source'] == 'SERVIDOR' ? 'Chave atual: a do servidor' : 'Nenhuma chave: quem responde é o assistente interno.'),
      const SizedBox(height: 4),
      const Text('A chave é testada com o provedor antes de salvar, fica cifrada no servidor e nunca aparece de novo.',
          style: TextStyle(color: EngColors.muted, fontSize: 12)),
      if (!canStore)
        const Text('Este servidor não tem o segredo de cifra: cadastro de chave pelo sistema indisponível.',
            style: TextStyle(color: EngColors.warning)),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        initialValue: _provider,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Provedor'),
        items: [for (final p in (s['providers'] as List? ?? const [])) DropdownMenuItem(value: '$p', child: Text(aiProviderLabels[p] ?? '$p'))],
        onChanged: (v) => setState(() => _provider = v),
      ),
      TextField(controller: _key, obscureText: true, enableSuggestions: false, autocorrect: false, enabled: canStore,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: keySet ? 'Nova chave (em branco mantém a atual)' : 'Chave do provedor')),
      TextField(controller: _budget, keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Orçamento mensal (US\$)', helperText: 'Zero desliga a IA externa; o assistente interno continua.')),
      const SizedBox(height: 12),
      if (_saved != null) Semantics(liveRegion: true, child: Text(_saved!, style: const TextStyle(color: EngColors.green))),
      FilledButton(
        onPressed: _busy ? null : () async {
          // Redesign v2 (desenho patrao-configurar-ia): resumo antes de salvar; a chave nunca aparece inteira.
          final k = _key.text.trim();
          final ok = await reviewSheet(context, title: 'Conferir configuração da IA', rows: [
            ('Provedor', aiProviderLabels[_provider] ?? _provider ?? '—'),
            ('Credencial', k.isNotEmpty ? 'nova, terminada em ${k.length > 4 ? k.substring(k.length - 4) : '••••'}'
                : keySet ? 'mantém •••• ${s['key_hint']}' : 'nenhuma (assistente interno)'),
            ('Limite de uso', 'US\$ ${formatDecimal(decimalText(_budget.text.trim().isEmpty ? '0' : _budget.text.trim()))} por mês'),
            ('Fontes permitidas', 'Só os registros que cada pessoa já pode ver (conferido no servidor)'),
          ], note: k.isEmpty ? null : 'A chave é testada com o provedor antes de salvar; se o teste falhar, nada é gravado.',
              confirm: k.isEmpty ? 'Salvar' : 'Testar e salvar');
          if (!ok || !mounted) return;
          await _run((api) => api.sendJson('PUT', '/api/v1/ai/settings', {
            'provider': _provider, 'api_key': k.isEmpty ? null : k,
            'budget_usd': _budget.text.trim().replaceAll(',', '.'),
          }), k.isEmpty ? 'Configuração salva.' : 'Chave conferida com o provedor e salva.');
        },
        child: Text(_busy ? 'Conferindo…' : _key.text.trim().isEmpty ? 'Salvar' : 'Testar e salvar'),
      ),
      if (keySet)
        OutlinedButton(onPressed: _busy ? null : () => _run((api) => api.sendJson('POST', '/api/v1/ai/settings/key-removal', null),
            'Chave apagada.'), child: const Text('Apagar chave')),
    ]);
  }
}

String labelOfState(Object? s) => aiStateLabels[str(s)] ?? str(s);

/// Fonte da resposta → tela correspondente do app (o servidor só devolve fontes que o usuário pôde consultar).
Widget? aiSourceScreen(String href) {
  if (href.startsWith('/operation/fleet/')) return OwnerVehicleScreen(id: href.substring('/operation/fleet/'.length));
  return switch (href) {
    '/reports' => const ReportsScreen(),
    '/reports/categories' => const CategoriesScreen(),
    '/reports/goals' => const GoalsAdminScreen(),
    '/finance/taxes' => const OwnerTaxesScreen(),
    '/finance/payroll' => const OwnerPayrollScreen(),
    '/finance/documents' => const AccountingDocumentsScreen(),
    '/operation/stock' => const OwnerStockScreen(),
    '/finance/receivables' => const ReceivablesScreen(),
    '/finance/payables' => const PayablesScreen(),
    '/reports/customers' => const CustomerRankingScreen(),
    '/sales/orders' => const OwnerOrdersScreen(),
    _ => null,
  };
}

class AiAnswerCard extends StatelessWidget {
  const AiAnswerCard({super.key, required this.q});
  final J q;
  @override
  Widget build(BuildContext context) {
    final tools = items(q, 'tools');
    final lim = [for (final l in (q['limitations'] as List?) ?? const []) '$l'];
    final sources = items(q, 'sources');
    return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Você: ${str(q['question'])}', style: const TextStyle(color: EngColors.muted)),
      StateChip(str(q['state']) == 'ANSWERED' ? 'CONFIRMED' : 'ERROR', {
        'CONFIRMED': labelOfState(q['state']), 'ERROR': labelOfState(q['state'])}),
      const SizedBox(height: 6),
      Text(q['answer'] == null ? 'Sem resposta${q['error_code'] == null ? '' : ' (${q['error_code']})'}. Nenhum dado foi alterado.'
          : str(q['answer'])),
      const SizedBox(height: 8),
      KV('Período', '${brDate(q['from'])} a ${brDate(q['to'])}'),
      KV('Dados até', brDateTime(q['cutoff_at'])),
      KV('Consultas', tools.isEmpty ? 'nenhuma' : [for (final t in tools)
        '${t['label']}${t['ok'] == true ? '' : t['error'] == 'SEM_PERMISSAO' ? ' (sem permissão)' : ' (${t['error']})'}'].join(' · ')),
      q['provider'] == 'interno'
          ? const KV('Quem respondeu', 'Assistente interno · sem custo')
          : KV('Modelo e custo', '${q['model'] ?? '—'} · US\$ ${q['cost_usd']}'),
      if (lim.isNotEmpty) ...[
        const SectionTitle('O que faltou ou ficou de fora'),
        for (final l in lim) Text('• $l'),
      ],
      if (sources.isNotEmpty) ...[
        const SectionTitle('Fontes'),
        for (final s in sources)
          Builder(builder: (context) {
            final screen = aiSourceScreen(str(s['href']));
            return TextButton(onPressed: screen == null ? null : () => pushScreen(context, str(s['label']), screen),
                child: Text(str(s['label'])));
          }),
      ],
    ])));
  }
}
