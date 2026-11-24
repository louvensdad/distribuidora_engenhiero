import 'package:engenheiro_core/engenheiro_core.dart';
import 'package:material_ui/material_ui.dart';

/// Engenheiro Entregas (br.com.engenheiro.entregas): coordenação, despacho, motoristas e veículos.
/// O motorista usa ESTE app (não há quinto app) e só vê o que foi atribuído a ele.
final config = AppConfig(
  appName: 'Engenheiro Entregas',
  applicationId: 'br.com.engenheiro.entregas',
  clientId: 'engenheiro-entregas',
  audienceDescription: 'Entregas, motoristas e veículos',
  // Redesign v2 (ADR-036, Fase 5). Motorista (trips.confirm): Minha operação, Minha viagem, Entregas, Meu veículo e
  // Mais. Coordenação (sem trips.confirm): "Pedidos" no lugar de "Minha viagem" e "Veículos" no lugar de
  // "Meu veículo" (decisão do responsável, 24/11/2026). Caixa, Clientes e a lista de viagens foram para o Mais.
  destinations: [
    Destination(id: 'operacao', label: 'Minha operação', shortLabel: 'Operação', icon: 'home',
        anyOf: const ['trips.view', 'orders.delivery.view', 'vehicles.view', 'own_cash.view'],
        builder: (_) => const DeliveryShiftScreen()),
    Destination(id: 'viagem', label: 'Minha viagem', shortLabel: 'Viagem', icon: 'route', anyOf: const ['trips.confirm'],
        builder: (_) => const MyTripScreen(),
        otherwise: Destination(id: 'pedidos', label: 'Pedidos', icon: 'order', anyOf: const ['orders.delivery.view'],
            builder: (_) => const OrdersScreen(type: 'DELIVERY'))),
    Destination(id: 'entregas', label: 'Entregas', icon: 'truck', anyOf: const ['trips.view'], builder: (_) => const DeliveriesTab()),
    Destination(id: 'veiculo', label: 'Meu veículo', shortLabel: 'Veículo', icon: 'car', anyOf: const ['trips.confirm'],
        builder: (_) => const VehiclesScreen(),
        otherwise: Destination(id: 'veiculos', label: 'Veículos', icon: 'car', anyOf: const ['vehicles.view', 'fuel.create'],
            builder: (_) => const VehiclesScreen())),
    Destination(id: 'mais', label: 'Mais', icon: 'settings',
        anyOf: const ['trips.view', 'orders.delivery.view', 'vehicles.view', 'fuel.create', 'own_cash.view', 'customers.view'],
        builder: (_) => const DeliveryMoreScreen()),
  ],
);

void main() => runApp(EngenheiroApp(config: config));
