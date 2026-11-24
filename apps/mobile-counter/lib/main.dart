import 'package:engenheiro_core/engenheiro_core.dart';
import 'package:material_ui/material_ui.dart';

/// Engenheiro Retirada (br.com.engenheiro.retirada): balcão e recebimento interno de fornecedores.
final config = AppConfig(
  appName: 'Engenheiro Retirada',
  applicationId: 'br.com.engenheiro.retirada',
  clientId: 'engenheiro-retirada',
  audienceDescription: 'Balcão, retirada e recebimento de fornecedores',
  // Redesign v2 (ADR-036, Fase 4): Meu turno, Pedidos, Meu caixa, Receber fornecedor e Mais. Atendimento e Estoque
  // foram para o Mais; "Novo atendimento" fica no Meu turno. Cada aba depende só de capacidades do servidor.
  destinations: [
    Destination(id: 'turno', label: 'Meu turno', icon: 'home',
        anyOf: const ['orders.pickup.view', 'own_cash.view', 'inventory.receipts.view', 'customers.view'],
        builder: (_) => const CounterShiftScreen()),
    Destination(id: 'pedidos', label: 'Pedidos', icon: 'order', anyOf: const ['orders.pickup.view'], builder: (_) => const OrdersScreen()),
    Destination(id: 'caixa', label: 'Meu caixa', icon: 'cash', anyOf: const ['own_cash.view'], builder: (_) => const CashScreen()),
    Destination(id: 'recebimentos', label: 'Receber fornecedor', shortLabel: 'Fornecedor', icon: 'supplier', anyOf: const ['inventory.receipts.view'],
        builder: (_) => const ReceiptsScreen()),
    Destination(id: 'mais', label: 'Mais', icon: 'settings',
        anyOf: const ['customers.view', 'inventory.stock.view', 'orders.pickup.view', 'own_cash.view', 'inventory.receipts.view'],
        builder: (_) => const CounterMoreScreen()),
  ],
);

void main() => runApp(EngenheiroApp(config: config));
