import 'package:engenheiro_core/engenheiro_core.dart';
import 'package:engenheiro_design/engenheiro_design.dart';
import 'package:material_ui/material_ui.dart';

/// Engenheiro Patrão (br.com.engenheiro.gestao): paridade com o site + Central dos outros três setores (F14).
/// Tudo o que o dono faz aqui vai com a conta e o client dele (engenheiro-gestao); o servidor decide o que pode.
final config = AppConfig(
  appName: 'Engenheiro Patrão',
  applicationId: 'br.com.engenheiro.gestao',
  clientId: 'engenheiro-gestao',
  audienceDescription: 'Gestão completa e central dos setores',
  // design/01_DIRECAO_VISUAL: "Patrão: Início, Central, Relatórios, IA e Mais. Aprovações ficam visíveis na Central e no Início."
  destinations: [
    Destination(id: 'inicio', label: 'Início', icon: 'home', builder: (c) => OwnerHomeScreen(
        openApprovals: () => pushScreen(c, 'Aprovações', const ApprovalsScreen()))),
    Destination(id: 'central', label: 'Central', icon: 'dashboard', builder: (_) => const OwnerCentralScreen(enter: sectorShortcuts)),
    Destination(id: 'relatorios', label: 'Relatórios', icon: 'report', anyOf: const ['reports.view'],
        builder: (_) => const OwnerReportsHub()),
    // F15: a mesma IA do site (servidor); sem chave no servidor a tela mostra NÃO CONFIGURADA.
    Destination(id: 'ia', label: 'IA', icon: 'ai', anyOf: const ['ai.view'], builder: (_) => const OwnerAiScreen()),
    Destination(id: 'mais', label: 'Mais', icon: 'settings', builder: (_) => const ModulesScreen()),
  ],
);

/// "Entrar no setor" a partir da central (P03), com as mesmas telas do resto do app.
const sectorShortcuts = <String, List<(String, Widget)>>{
  'COUNTER': [('Pedidos', OwnerOrdersScreen()), ('Estoque', OwnerStockScreen()), ('Recebimentos', ReceiptsScreen())],
  'DELIVERY': [('Viagens', OwnerTripsScreen()), ('Frota', FleetScreen())],
  'ACCOUNTING': [('Guias', OwnerTaxesScreen()), ('Folha', OwnerPayrollScreen()), ('Notas', InvoicesScreen()),
    ('Documentos', AccountingDocumentsScreen())],
};

void main() => runApp(EngenheiroApp(config: config));

/// P12 — Mais (redesign v2, desenho patrao-mais): busca e todos os módulos do site no celular, além de Minha conta.
/// Cada item aparece só com a permissão correspondente (o servidor confere de novo em cada tela).
class ModulesScreen extends StatelessWidget {
  const ModulesScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final me = EngScope.of(context).me;
    Widget item(String icon, String title, String sub, Widget screen) =>
        EngNavCard(icon: icon, title: title, subtitle: sub, onTap: () => pushScreen(context, title, screen));
    return ListView(padding: const EdgeInsets.all(16), children: [
      Semantics(
        button: true,
        label: 'Buscar registro ou função',
        excludeSemantics: true,
        child: Material(
          color: EngColors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(EngSize.radiusPanel),
              side: const BorderSide(color: EngColors.border)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => pushScreen(context, 'Buscar registro', const OwnerSearchScreen()),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 18, vertical: 16),
              child: Row(children: [
                EngIcon('search', color: EngColors.muted),
                SizedBox(width: 12),
                Expanded(child: Text('Buscar pedido, viagem, placa, cliente…', style: TextStyle(color: EngColors.muted, fontSize: 16))),
              ]),
            ),
          ),
        ),
      ),
      const SizedBox(height: 16),
      item('order', 'Vendas e operação', 'Pedidos, clientes, fornecedores, produtos, estoque, frota e viagens', const OperationHubScreen()),
      item('wallet', 'Financeiro', 'Contas, despesas, pagar e receber, fechamento, Open Finance', const FinanceHubScreen()),
      if (me.can('taxes.view') || me.can('payroll.view') || me.can('invoices.view') || me.can('documents.view'))
        item('tax', 'Contabilidade', 'Guias, folha, notas fiscais e documentos privados', const AccountingHubScreen()),
      item('users', 'Equipe e acessos', 'Pessoas, permissões, funcionários, cargos, folgas e unidades', const TeamHubScreen()),
      if (me.can('audit.view'))
        item('history', 'Histórico', 'Cada movimento com autor, app e o que mudou', const HistoryScreen()),
      if (me.can('own_cash.view')) item('cash', 'Meu caixa', 'Fundo, recebimentos em dinheiro e fechamento', const CashScreen()),
      item('approve', 'Aprovações', 'Tudo que espera a sua decisão', const ApprovalsScreen()),
      EngNavCard(icon: 'shield', title: 'Minha conta', subtitle: '${me.displayName} · sair, unidade e o que você pode fazer',
          onTap: () => pushRaw(context, const AccountScreen())),
      const SizedBox(height: 8),
      FilledButton(onPressed: () => pushScreen(context, 'Buscar registro', const OwnerSearchScreen()), child: const Text('Buscar registro')),
    ]);
  }
}

class AccountingHubScreen extends StatelessWidget {
  const AccountingHubScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final me = EngScope.of(context).me;
    Widget item(String title, String sub, Widget screen) =>
        Card(child: ListTile(title: Text(title), subtitle: Text(sub), onTap: () => pushScreen(context, title, screen)));
    return ListView(padding: const EdgeInsets.all(16), children: [
      if (me.can('taxes.view')) item('Guias e impostos', 'Aprovar, devolver e pagar', const OwnerTaxesScreen()),
      if (me.can('payroll.view')) item('Folha de pagamento', 'Aprovar, devolver, pagar e exportar', const OwnerPayrollScreen()),
      if (me.can('invoices.view')) item('Notas fiscais', 'Conferir, transmitir, consultar, cancelar', const InvoicesScreen()),
      if (me.can('documents.view')) item('Documentos', 'Arquivos privados e solicitações', const AccountingDocumentsScreen()),
    ]);
  }
}
