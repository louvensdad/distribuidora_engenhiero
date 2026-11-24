import 'package:engenheiro_design/engenheiro_design.dart';
import 'package:material_ui/material_ui.dart';

import '../engenheiro_app.dart' show AccountScreen, EngTabs;
import '../labels.dart';
import '../scope.dart';
import 'activity_screen.dart';
import 'customers_screen.dart';
import 'inventory_screens.dart';
import 'orders_screens.dart';
import 'owner/kit.dart';
import 'reports_screens.dart' show todaySaoPaulo;

/// Redesign v2, app Retirada — "Meu turno" (desenho retirada-inicio): caixa do turno, pedidos para retirar e
/// recebimentos do dia, só do que o servidor devolve para esta pessoa (cada bloco depende da própria permissão).
/// Atalho "Novo atendimento" (decisão do responsável, 24/11/2026): Atendimento saiu das abas e foi para o Mais.
class CounterShiftScreen extends StatelessWidget {
  const CounterShiftScreen({super.key});

  static const _openStates = ['READY', 'CONFIRMED'];

  @override
  Widget build(BuildContext context) {
    final me = EngScope.of(context).me;
    final today = todaySaoPaulo();
    return JsonView(
      live: true,
      load: (api) async => {
        if (me.can('own_cash.view')) 'cash': await api.getJson('/api/v1/cash-sessions/current'),
        if (me.can('orders.pickup.view'))
          for (final st in _openStates)
            'o$st': await api.getJson('/api/v1/orders', {'type': 'PICKUP', 'state': st, 'limit': '20'}),
        if (me.can('inventory.receipts.view'))
          'rec': await api.getJson('/api/v1/inventory/receipts', {'limit': '50'}),
      },
      builder: (context, d, reload) {
        final cash = (d['cash'] as J?)?['session'] as J?;
        final orders = [for (final st in _openStates) if (d['o$st'] != null) ...items(d['o$st'] as J)];
        final moreOrders = _openStates.any((st) => (d['o$st'] as J?)?['next_cursor'] != null);
        final receipts = d['rec'] == null
            ? const <J>[]
            : items(d['rec'] as J).where((r) {
                final at = DateTime.tryParse(str(r['received_at']))?.toLocal();
                return at != null && at.year == today.year && at.month == today.month && at.day == today.day;
              }).toList();
        void go(String tab, String title, Widget screen) {
          if (!EngTabs.open(context, tab)) pushScreen(context, title, screen);
        }

        return [
          if (me.can('orders.pickup.create')) ...[
            FilledButton(onPressed: () async {
              final created = await pushRaw<bool>(context, const NewOrderScreen());
              if (created == true) reload();
            }, child: const Text('Novo pedido')),
            const SizedBox(height: 8),
          ],
          if (me.can('customers.view')) ...[
            OutlinedButton(onPressed: () => pushScreen(context, 'Atendimento', const CustomersScreen()),
                child: const Text('Novo atendimento')),
            const SizedBox(height: 16),
          ],
          if (me.can('own_cash.view'))
            cash == null
                ? EngNoticeCard(
                    attention: true,
                    title: 'Caixa fechado',
                    message: 'Abra o caixa com o fundo antes de receber em dinheiro.',
                    onTap: () => go('caixa', 'Meu caixa', const CashScreen()))
                : EngNavCard(
                    icon: 'cash',
                    pill: 'CAIXA ABERTO',
                    title: 'Caixa do turno',
                    subtitle: 'Desde ${brDateTime(cash['opened_at'])} · fundo ${formatMoney(strOrNull(cash['opening_float']))}',
                    detail: 'Entradas ${formatMoney(strOrNull(cash['cash_in']))} · saídas ${formatMoney(strOrNull(cash['cash_out']))}'
                        ' · esperado ${formatMoney(strOrNull(cash['expected']))}',
                    onTap: () => go('caixa', 'Meu caixa', const CashScreen())),
          if (me.can('orders.pickup.view')) ...[
            EngNavCard(
              icon: 'order',
              title: 'Pedidos para retirar',
              subtitle: orders.isEmpty
                  ? 'Nenhum pedido reservado ou pronto'
                  : '${orders.length}${moreOrders ? ' ou mais' : ''} reservado(s) ou pronto(s)',
              detail: orders.isEmpty
                  ? null
                  : [
                      for (final o in orders.take(3))
                        '#${o['number']} ${o['customer_name']} · ${orderStateLabels[o['state']] ?? o['state']} · '
                            '${paymentStateLabels[o['payment_state']] ?? o['payment_state']}',
                    ].join('\n'),
              onTap: () => go('pedidos', 'Pedidos', const OrdersScreen()),
            ),
          ],
          if (me.can('inventory.receipts.view'))
            EngNavCard(
              icon: 'supplier',
              title: 'Recebimentos do dia',
              subtitle: receipts.isEmpty
                  ? 'Nenhum recebimento hoje'
                  : '${receipts.length} recebimento(s) hoje · '
                      '${receipts.where((r) => r['status'] == 'DRAFT').length} para conferir',
              detail: receipts.isEmpty ? null : receipts.take(3).map((r) => '${r['supplier_name']} · ${r['status'] == 'DRAFT' ? 'rascunho' : 'conferido'}').join('\n'),
              onTap: () => go('recebimentos', 'Receber fornecedor', const ReceiptsScreen()),
            ),
        ];
      },
    );
  }
}

/// Redesign v2, app Retirada — "Mais" (desenho retirada-mais): atendimento, estoque, meus registros e minha conta.
/// Cada item aparece só com a permissão correspondente (o servidor confere de novo em cada tela).
class CounterMoreScreen extends StatelessWidget {
  const CounterMoreScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final me = EngScope.of(context).me;
    Widget item(String icon, String title, String sub, Widget screen) =>
        EngNavCard(icon: icon, title: title, subtitle: sub, onTap: () => pushScreen(context, title, screen));
    return ListView(padding: const EdgeInsets.all(16), children: [
      if (me.can('customers.view')) item('users', 'Atendimento', 'Buscar e cadastrar cliente', const CustomersScreen()),
      if (me.can('inventory.stock.view')) item('inventory', 'Consulta de estoque', 'Físico, reservado e disponível por produto', const StockScreen()),
      // A lista de movimentos exige audit.view no servidor e não há endpoint de "meus registros" para o balcão:
      // sem a permissão o item não aparece (antes levava a "Sem permissão").
      if (me.can('audit.view'))
        item('history', 'Meus registros', 'O que você fez, com data, hora e situação', const ActivityScreen()),
      EngNavCard(icon: 'shield', title: 'Minha conta', subtitle: '${me.displayName} · unidade, o que você pode fazer e sair',
          onTap: () => pushRaw(context, const AccountScreen())),
    ]);
  }
}
