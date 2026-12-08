import 'package:engenheiro_api/engenheiro_api.dart';
import 'package:engenheiro_design/engenheiro_design.dart';
import 'package:material_ui/material_ui.dart';

import '../engenheiro_app.dart' show AccountScreen, EngTabs;
import '../labels.dart';
import '../scope.dart';
import 'activity_screen.dart';
import 'customers_screen.dart';
import 'delivery_screens.dart';
import 'orders_screens.dart';
import 'owner/kit.dart';
import 'reports_screens.dart' show todaySaoPaulo;
import '../rodizio.dart';

/// Redesign v2, app Entregas (ADR-036, Fase 5). Quem confirma viagem (`trips.confirm`) é tratado como motorista;
/// a coordenação (`orders.delivery.view` sem `trips.confirm`) vê "Pedidos" no lugar de "Minha viagem" (decisão do
/// responsável, 24/11/2026). Tudo depende só das capacidades e dos dados devolvidos pelo servidor.
bool isDriver(Me me) => me.can('trips.confirm');

/// Viagem em andamento do motorista: em rota primeiro, depois atribuída, depois retornada aguardando conferência.
TripSummaryInfo? activeTrip(List<TripSummaryInfo> trips) {
  for (final st in const ['DEPARTED', 'ASSIGNED', 'RETURNED']) {
    final t = trips.where((x) => x.state == st).firstOrNull;
    if (t != null) return t;
  }
  return null;
}

void _go(BuildContext context, String tab, String title, Widget screen) {
  if (!EngTabs.open(context, tab)) pushScreen(context, title, screen);
}

/// "Minha operação" (desenho entregas-inicio): viagem atribuída, pedidos na rota e veículo do turno; para a
/// coordenação, viagens por situação e pedidos de entrega reservados.
class DeliveryShiftScreen extends StatelessWidget {
  const DeliveryShiftScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final me = EngScope.of(context).me;
    final driver = isDriver(me);
    return JsonView(
      live: true,
      load: (api) async {
        final trips = me.can('trips.view') ? await api.trips() : const <TripSummaryInfo>[];
        final active = driver ? activeTrip(trips) : null;
        return {
          'trips': trips,
          if (active != null) 'detail': await api.trip(active.id),
          if (!driver && me.can('orders.delivery.view'))
            'orders': await api.getJson('/api/v1/orders', {'type': 'DELIVERY', 'state': 'CONFIRMED', 'limit': '50'}),
          // ADR-046: o motorista lança as entregas que vai fazer; o servidor devolve só as dele.
          // ADR-049: carros do motorista (e da viagem) para o aviso de rodízio; falha não derruba a tela.
          if (me.can('vehicles.view'))
            'vehicles': await api.vehicles().then<List<VehicleInfo>?>((v) => v, onError: (Object _) => null),
          if (driver && me.can('orders.delivery.view'))
            'mine': await api.getJson('/api/v1/orders', {'type': 'DELIVERY', 'limit': '20'}),
          if (me.can('own_cash.view')) 'cash': await api.getJson('/api/v1/cash-sessions/current'),
        };
      },
      builder: (context, d, reload) {
        final trips = d['trips'] as List<TripSummaryInfo>;
        final cash = (d['cash'] as J?)?['session'] as J?;
        final cashCard = me.can('own_cash.view')
            ? (cash == null
                ? EngNoticeCard(title: 'Caixa fechado', message: 'Abra o caixa antes de receber em dinheiro.',
                    onTap: () => pushScreen(context, 'Caixa', const CashScreen()))
                : EngNavCard(icon: 'cash', pill: 'CAIXA ABERTO', title: 'Meu caixa',
                    subtitle: 'Esperado ${formatMoney(strOrNull(cash['expected']))}',
                    detail: 'Entradas ${formatMoney(strOrNull(cash['cash_in']))} · saídas ${formatMoney(strOrNull(cash['cash_out']))}',
                    onTap: () => pushScreen(context, 'Caixa', const CashScreen())))
            : null;
        final rodizio = _rodizioCards(d, driver);
        if (driver) {
          final t = d['detail'] as TripInfo?;
          final next = t == null ? null : tripSteps(t).where((s) => s.state != EngStepState.done).firstOrNull;
          final pending = t?.stops.where((s) => s.state == 'PENDING').toList() ?? const <TripStopInfo>[];
          return [
            greetingHeader(me.displayName, 'MINHA ROTA', 'Viagem, entregas e veículo do turno.'),
            ...rodizio,
            if (me.can('orders.delivery.create')) ...[
              FilledButton.icon(onPressed: () async {
                final created = await pushRaw<bool>(context, const NewOrderScreen(type: 'DELIVERY'));
                if (created == true) reload();
              }, icon: const Icon(Icons.add), label: const Text('Lançar entrega')),
              const SizedBox(height: 12),
            ],
            if (d['mine'] != null) ..._myOrdersCards(context, items(d['mine'] as J), hasTrip: t != null),
            if (t == null)
              const EngNoticeCard(title: 'Nenhuma viagem atribuída',
                  message: 'Quando a coordenação atribuir uma viagem a você, ela aparece aqui.')
            else ...[
              EngNavCard(
                icon: 'route',
                pill: labelOf(tripStateLabels, t.state).toUpperCase(),
                title: 'Viagem atribuída',
                subtitle: 'V${t.number} · ${brDate(t.plannedDate)}',
                detail: next == null ? 'Todas as etapas concluídas' : 'Sua próxima etapa: ${next.title}',
                onTap: () => _go(context, 'viagem', 'Minha viagem', const MyTripScreen()),
              ),
              EngNavCard(
                icon: 'order',
                title: 'Pedidos na rota',
                subtitle: '${t.stops.length - pending.length} de ${t.stops.length} parada(s) registrada(s)',
                detail: pending.isEmpty
                    ? null
                    : [for (final s in pending.take(3)) '${s.seq}. #${s.order.number} ${s.order.customerName}'].join('\n'),
                onTap: () => _go(context, 'entregas', 'Entregas', const DeliveriesScreen()),
              ),
              EngNavCard(
                icon: 'car',
                title: 'Veículo do turno',
                subtitle: t.plate == null ? 'Sem veículo na viagem' : '${t.vehicleModel ?? ''} · ${t.plate}',
                detail: t.departureOdometer == null ? null : 'Saída com ${formatDecimal(t.departureOdometer)} km',
                onTap: () => _go(context, 'veiculo', 'Meu veículo', const VehiclesScreen()),
              ),
            ],
            ?cashCard,
            if (t != null) ...[
              const SizedBox(height: 4),
              FilledButton(onPressed: () => _go(context, 'viagem', 'Minha viagem', const MyTripScreen()),
                  child: const Text('Abrir viagem')),
              const SizedBox(height: 8),
              OutlinedButton(onPressed: () => _go(context, 'entregas', 'Entregas', const DeliveriesScreen()),
                  child: const Text('Registrar ocorrência numa entrega')),
            ],
          ];
        }
        int count(String st) => trips.where((x) => x.state == st).length;
        final orders = d['orders'] == null ? null : items(d['orders'] as J);
        final moreOrders = (d['orders'] as J?)?['next_cursor'] != null;
        return [
          greetingHeader(me.displayName, 'MINHA OPERAÇÃO', 'Viagens, pedidos de entrega e veículos.'),
          ...rodizio,
          if (me.can('trips.assign') && me.can('trips.create')) ...[
            FilledButton(onPressed: () async {
              final id = await pushRaw<String>(context, const DispatchScreen());
              if (id != null && context.mounted) await pushRaw(context, TripDetailScreen(id: id));
              reload();
            }, child: const Text('Organizar viagem')),
            const SizedBox(height: 8),
          ],
          if (me.can('orders.delivery.create')) ...[
            OutlinedButton(onPressed: () async {
              final created = await pushRaw<bool>(context, const NewOrderScreen(type: 'DELIVERY'));
              if (created == true) reload();
            }, child: const Text('Novo pedido de entrega')),
            const SizedBox(height: 16),
          ],
          if (me.can('trips.view'))
            EngNavCard(
              icon: 'route',
              title: 'Viagens',
              subtitle: '${count('ASSIGNED')} atribuída(s) · ${count('DEPARTED')} em rota',
              detail: '${count('RETURNED')} aguardando conferência da prestação',
              onTap: () => _go(context, 'entregas', 'Viagens', const TripsScreen()),
            ),
          if (orders != null)
            EngNavCard(
              icon: 'order',
              title: 'Pedidos de entrega reservados',
              subtitle: orders.isEmpty ? 'Nenhum pedido reservado' : '${orders.length}${moreOrders ? ' ou mais' : ''} pedido(s)',
              detail: orders.isEmpty
                  ? null
                  : [for (final o in orders.take(3)) '#${o['number']} ${o['customer_name']} · ${formatMoney(strOrNull(o['total']))}'].join('\n'),
              onTap: () => _go(context, 'pedidos', 'Pedidos', const OrdersScreen(type: 'DELIVERY')),
            ),
          if (me.can('vehicles.view'))
            EngNavCard(icon: 'car', title: 'Veículos', subtitle: 'Odômetro, revisão, consumo e alertas',
                onTap: () => _go(context, 'veiculos', 'Veículos', const VehiclesScreen())),
          ?cashCard,
        ];
      },
    );
  }
}

/// Aviso de rodízio de hoje (ADR-049): motorista vê o carro da viagem e os dele; a coordenação vê os da frota.
List<Widget> _rodizioCards(J d, bool driver) {
  final today = todaySaoPaulo();
  final plates = <String>{
    if ((d['detail'] as TripInfo?)?.plate case final String p) p,
    for (final v in (d['vehicles'] as List<VehicleInfo>?) ?? const <VehicleInfo>[]) v.plate,
  }.where((p) => inRodizio(p, today)).toList()..sort();
  return [
    for (final p in plates)
      EngNoticeCard(attention: true, title: 'Rodízio hoje: placa $p', message: rodizioMessage(p)),
  ];
}

/// Entregas que o motorista lançou (só as dele, filtradas pelo servidor). ADR-050: enquanto houver cliente sem
/// entrega concluída, o lembrete fica no topo — "faltam 5 entregas" — até concluir tudo.
List<Widget> _myOrdersCards(BuildContext context, List<J> mine, {required bool hasTrip}) {
  const open = {'CONFIRMED', 'READY', 'PARTIALLY_FULFILLED'};
  final pending = mine.where((o) => open.contains(o['state'])).toList();
  final done = mine.where((o) => o['state'] == 'FULFILLED').length;
  void openList() => _go(context, 'pedidos', 'Pedidos de entrega', const OrdersScreen(type: 'DELIVERY'));
  return [
    if (pending.isNotEmpty)
      EngNoticeCard(
        attention: true,
        title: pending.length == 1 ? 'Falta 1 entrega' : 'Faltam ${pending.length} entregas',
        count: pending.length,
        message: [
          for (final o in pending.take(6)) '• ${o['customer_name']} (#${o['number']})',
          if (pending.length > 6) '… e mais ${pending.length - 6}',
          if (!hasTrip) 'Sem carro liberado: peça ao patrão para liberar o carro (organizar a viagem).'
          else 'Conclua cada uma em Entregas: receba e confirme a entrega.',
        ].join('\n'),
        onTap: hasTrip ? () => _go(context, 'entregas', 'Entregas', const DeliveriesScreen()) : openList,
      )
    else if (mine.isNotEmpty)
      const EngNoticeCard(title: 'Todas as entregas concluídas', message: 'Nenhum cliente esperando. Bom trabalho!'),
    EngNavCard(
      icon: 'order',
      title: 'Minhas entregas lançadas',
      subtitle: mine.isEmpty ? 'Nenhuma ainda: toque em Lançar entrega' : '$done de ${mine.length} concluída(s)',
      detail: mine.isEmpty
          ? null
          : [
              for (final o in mine.take(5))
                '#${o['number']} ${o['customer_name']} · ${formatMoney(strOrNull(o['total']))} · '
                    '${labelOf(orderStateLabels, '${o['state']}')}'
            ].join('\n'),
      onTap: openList,
    ),
  ];
}

/// "Minha viagem" (desenho entregas-viagem): a viagem em andamento do motorista, com as cinco etapas.
class MyTripScreen extends StatefulWidget {
  const MyTripScreen({super.key});
  @override
  State<MyTripScreen> createState() => _MyTripScreenState();
}

class _MyTripScreenState extends State<MyTripScreen> {
  TripSummaryInfo? _active;
  bool _loaded = false;
  ApiException? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded && _error == null) _load();
  }

  Future<void> _load() async {
    setState(() {
      _loaded = false;
      _error = null;
    });
    try {
      final trips = await EngScope.of(context).api.trips();
      if (mounted) {
        setState(() {
          _active = activeTrip(trips);
          _loaded = true;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return _error!.isForbidden
          ? const ForbiddenStateView()
          : ErrorStateView(message: _error!.message, requestId: _error!.requestId, offline: _error!.isNetwork, onRetry: _load);
    }
    if (!_loaded) return const LoadingState();
    final a = _active;
    if (a == null) {
      return Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        const EmptyState(title: 'Nenhuma viagem em andamento',
            message: 'Quando a coordenação atribuir uma viagem a você, ela aparece aqui.'),
        TextButton(onPressed: _load, child: const Text('Atualizar')),
      ]);
    }
    return TripDetailScreen(key: ValueKey(a.id), id: a.id, embedded: true);
  }
}

/// "Entregas" do motorista (desenho entregas-entregas): paradas das viagens atribuídas ou em rota, com pedido,
/// cliente, endereço autorizado (oculto se o servidor mascarar), situação e pagamento.
class DeliveriesScreen extends StatefulWidget {
  const DeliveriesScreen({super.key});
  @override
  State<DeliveriesScreen> createState() => _DeliveriesScreenState();
}

class _DeliveriesScreenState extends State<DeliveriesScreen> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final me = EngScope.of(context).me;
    return JsonView(
      live: true,
      load: (api) async {
        final trips = await api.trips();
        return {
          'trips': [
            for (final t in trips.where((x) => x.state == 'ASSIGNED' || x.state == 'DEPARTED')) await api.trip(t.id),
          ],
        };
      },
      builder: (context, d, reload) {
        final trips = d['trips'] as List<TripInfo>;
        final q = _q.trim().toLowerCase();
        final stops = [
          for (final t in trips)
            for (final s in t.stops)
              if (q.isEmpty || '${s.order.number}'.contains(q) || s.order.customerName.toLowerCase().contains(q)) (t, s),
        ];
        return [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: EngColors.selected, borderRadius: BorderRadius.circular(EngSize.radiusPanel)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Buscar, filtrar e conferir', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: EngColors.text)),
              const SizedBox(height: 10),
              TextField(
                onChanged: (v) => setState(() => _q = v),
                decoration: const InputDecoration(labelText: 'Buscar pelo número ou cliente', prefixIcon: Padding(
                    padding: EdgeInsets.all(12), child: EngIcon('search', size: 20))),
              ),
            ]),
          ),
          const SizedBox(height: 12),
          if (trips.isEmpty)
            const EngNoticeCard(title: 'Nenhuma entrega atribuída',
                message: 'As entregas aparecem quando uma viagem atribuída a você estiver pronta para sair ou em rota.')
          else if (stops.isEmpty)
            const EngNoticeCard(title: 'Nada encontrado', message: 'Nenhuma entrega com esse número ou cliente.'),
          for (final (t, s) in stops)
            Builder(builder: (context) {
              final o = s.order;
              final paid = o.paymentState == 'PAID' || o.paymentState == 'ON_ACCOUNT';
              final canAct = t.state == 'DEPARTED' && s.state == 'PENDING' && me.can('trips.confirm');
              return EngNavCard(
                icon: 'order',
                pill: labelOf(stopStateLabels, s.state).toUpperCase(),
                title: '#${o.number} ${o.customerName}',
                subtitle: o.maskedFields.contains('delivery.address') ? 'Endereço oculto' : (o.delivery?.address ?? 'Sem endereço'),
                detail: [
                  'Viagem V${t.number} · parada ${s.seq}',
                  paid ? '${labelOf(paymentStateLabels, o.paymentState)} — não cobrar' : 'Cobrar ${formatMoney(o.balanceDue)}',
                  if (t.state == 'ASSIGNED') 'Registre a saída na viagem antes de entregar',
                ].join('\n'),
                onTap: () async {
                  if (canAct) {
                    final changed = await pushRaw<bool>(context, StopScreen(trip: t, stop: s));
                    if (changed == true) reload();
                  } else {
                    await pushRaw(context, TripDetailScreen(id: t.id));
                    reload();
                  }
                },
              );
            }),
        ];
      },
    );
  }
}

/// "Entregas" da aba: o motorista vê as paradas; a coordenação, as viagens (com "Organizar viagem").
class DeliveriesTab extends StatelessWidget {
  const DeliveriesTab({super.key});
  @override
  Widget build(BuildContext context) => isDriver(EngScope.of(context).me) ? const DeliveriesScreen() : const TripsScreen();
}

/// "Mais" do app Entregas (desenho entregas-mais): o que saiu das abas, cada item com a própria permissão.
class DeliveryMoreScreen extends StatelessWidget {
  const DeliveryMoreScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final me = EngScope.of(context).me;
    final driver = isDriver(me);
    Widget item(String icon, String title, String sub, Widget screen) =>
        EngNavCard(icon: icon, title: title, subtitle: sub, onTap: () => pushScreen(context, title, screen));
    return ListView(padding: const EdgeInsets.all(16), children: [
      const EngPageHeader(eyebrow: 'MAIS', title: 'Encontre o que precisa.'),
      // Motorista que também atende pedidos: "Pedidos" não está nas abas dele.
      if (driver && me.can('orders.delivery.view'))
        item('order', 'Pedidos de entrega', 'Endereço, pagamento combinado e situação', const OrdersScreen(type: 'DELIVERY')),
      // A coordenação já tem a lista de viagens na aba Entregas.
      if (driver && me.can('trips.view')) item('route', 'Minhas viagens', 'Viagens anteriores e a atual', const TripsScreen()),
      if (me.can('own_cash.view')) item('cash', 'Caixa', 'Fundo, recebimentos em dinheiro e fechamento', const CashScreen()),
      if (me.can('customers.view')) item('users', 'Clientes', 'Buscar e cadastrar cliente', const CustomersScreen()),
      if (me.can('audit.view')) item('history', 'Meus registros', 'O que você fez, com data, hora e situação', const ActivityScreen()),
      EngNavCard(icon: 'shield', title: 'Minha conta', subtitle: '${me.displayName} · unidade, o que você pode fazer e sair',
          onTap: () => pushRaw(context, const AccountScreen())),
    ]);
  }
}
