import 'package:engenheiro_api/engenheiro_api.dart';
import 'package:engenheiro_core/engenheiro_core.dart';
import 'package:engenheiro_design/engenheiro_design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'accounting_test.dart' show login;
import 'app_test.dart' show j;
import 'delivery_test.dart' show trip;

/// Redesign v2, Fase 5 (ADR-036): app Entregas — etapas da viagem, aba alternativa da coordenação e lista de entregas.
TripInfo _trip(String state, {List<String> stopStates = const ['PENDING', 'PENDING'], String? returnOdo}) {
  final t = trip(state);
  final stops = [for (final (i, s) in (t['stops'] as List).indexed) {...(s as Map<String, dynamic>), 'state': stopStates[i]}];
  return TripInfo.fromJson({...t, 'stops': stops, 'return_odometer': returnOdo});
}

List<EngStepState> _states(TripInfo t) => [for (final s in tripSteps(t)) s.state];

void main() {
  test('etapas da viagem saem só do estado do servidor (sem saltos)', () {
    const d = EngStepState.done, c = EngStepState.current, t = EngStepState.todo;
    expect(_states(_trip('ASSIGNED')), [c, t, t, t, t]);
    expect(_states(_trip('DEPARTED')), [d, d, c, t, t]);
    expect(_states(_trip('DEPARTED', stopStates: ['DELIVERED', 'FAILED'])), [d, d, d, c, t]);
    expect(_states(_trip('RETURNED', stopStates: ['DELIVERED', 'FAILED'], returnOdo: '45300')), [d, d, d, d, c]);
    expect(_states(_trip('RECONCILED', stopStates: ['DELIVERED', 'DELIVERED'], returnOdo: '45300')), [d, d, d, d, d]);
    expect(tripSteps(_trip('DEPARTED', stopStates: ['DELIVERED', 'PENDING']))[2].detail, '1 de 2 parada(s) registrada(s)');
  });

  test('mesmo lugar da barra: "Minha viagem" para quem confirma viagem, "Pedidos" para a coordenação', () {
    final slot = Destination(id: 'viagem', label: 'Minha viagem', icon: 'route', anyOf: const ['trips.confirm'],
        builder: (_) => const SizedBox(),
        otherwise: Destination(id: 'pedidos', label: 'Pedidos', icon: 'order', anyOf: const ['orders.delivery.view'],
            builder: (_) => const SizedBox()));
    bool Function(String) caps(List<String> c) => c.contains;
    expect(slot.resolve(caps(['trips.view', 'trips.confirm']))?.label, 'Minha viagem');
    expect(slot.resolve(caps(['trips.view', 'orders.delivery.view']))?.label, 'Pedidos');
    expect(slot.resolve(caps(['trips.confirm', 'orders.delivery.view']))?.label, 'Minha viagem'); // motorista que também atende
    expect(slot.resolve(caps(['vehicles.view'])), isNull);
  });

  testWidgets('entregas do motorista: paradas da viagem em rota, endereço oculto pelo servidor e busca', (tester) async {
    await login(tester, (_) => const DeliveriesScreen(), const ['trips.view', 'trips.confirm'], (http.Request r) async {
      if (r.url.path == '/api/v1/trips') {
        return j(200, {'items': [
          {'id': 't1', 'number': 82, 'state': 'DEPARTED', 'planned_date': '2026-11-16', 'plate': 'ABC1D23', 'driver_name': 'Carlos',
            'stops': 2, 'delivered': 0},
          {'id': 't0', 'number': 80, 'state': 'RECONCILED', 'planned_date': '2026-11-15', 'plate': 'ABC1D23', 'driver_name': 'Carlos',
            'stops': 1, 'delivered': 1},
        ], 'next_cursor': null});
      }
      if (r.url.path == '/api/v1/trips/t1') return j(200, trip('DEPARTED'));
      return j(404, {}); // a viagem já conferida nem é buscada
    });
    expect(find.text('#1048 Cliente 1048'), findsOneWidget);
    expect(find.text('#1046 Cliente 1046'), findsOneWidget);
    expect(find.text('Endereço oculto'), findsOneWidget);
    expect(find.textContaining('Pago — não cobrar'), findsOneWidget);
    expect(find.textContaining('Cobrar R\$ 180,00'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Buscar pelo número ou cliente'), '1046');
    await tester.pumpAndSettle();
    expect(find.text('#1048 Cliente 1048'), findsNothing);
    expect(find.text('#1046 Cliente 1046'), findsOneWidget);
  });

  testWidgets('prestação: "Revisar prestação" mostra o resumo e só envia ao confirmar, com chave idempotente', (tester) async {
    http.Request? ret;
    await login(tester, (_) => const TripDetailScreen(id: 't1', embedded: true), const ['trips.view', 'trips.confirm', 'trips.close'],
        (http.Request r) async {
      if (r.method == 'POST' && r.url.path == '/api/v1/trips/t1/return') {
        ret = r;
        return j(200, {..._json('RETURNED'), 'return_odometer': '45300', 'cash_expected': '180.00', 'cash_declared': '180.00',
          'cash_difference': '0.00'});
      }
      if (r.url.path == '/api/v1/trips/t1') return j(200, _json('DEPARTED'));
      return j(404, {});
    });
    await tester.scrollUntilVisible(find.widgetWithText(TextField, 'Dinheiro entregue (R\$) *'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.enterText(find.widgetWithText(TextField, 'Odômetro de chegada (km) *'), '45.300');
    await tester.enterText(find.widgetWithText(TextField, 'Dinheiro entregue (R\$) *'), '180,00');
    await tester.ensureVisible(find.text('Revisar prestação'));
    await tester.tap(find.text('Revisar prestação'));
    await tester.pumpAndSettle();
    expect(ret, isNull);
    expect(find.text('Nada foi enviado ainda.'), findsOneWidget);
    expect(find.text('1 de 2'), findsOneWidget); // pedidos concluídos
    expect(find.text('1 parada(s)'), findsOneWidget); // devoluções e ocorrências
    final send = find.descendant(of: find.byType(BottomSheet), matching: find.widgetWithText(FilledButton, 'Enviar para conferência'));
    await tester.ensureVisible(send);
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(ret!.headers['Idempotency-Key'], matches(RegExp(r'^app-')));
    await tester.drag(find.byType(ListView).first, const Offset(0, 3000));
    await tester.pumpAndSettle();
    expect(find.textContaining('Enviada; aguardando conferência'), findsOneWidget);
  });
}

Map<String, dynamic> _json(String state) {
  final t = trip(state);
  final s = t['stops'] as List;
  return {...t, 'stops': [{...(s[0] as Map<String, dynamic>), 'state': 'DELIVERED'}, {...(s[1] as Map<String, dynamic>), 'state': 'FAILED'}]};
}
