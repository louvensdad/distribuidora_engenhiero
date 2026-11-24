import 'package:engenheiro_core/engenheiro_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'accounting_test.dart' show login;
import 'app_test.dart' show j;

/// Redesign v2, Fase 4 (ADR-036): Meu caixa e Meus registros da Retirada, sempre com dados do servidor.
const _session = {
  'id': 'c1', 'state': 'OPEN', 'opening_float': '100.00', 'cash_in': '75.00', 'cash_out': '10.00', 'expected': '165.00',
  'counted': null, 'difference': null, 'version': 1, 'opened_at': '2026-11-24T11:00:00Z',
};

void main() {
  testWidgets('meu caixa: blocos do desenho só com valores do servidor; outros meios não entram na gaveta', (tester) async {
    await login(tester, (_) => const CashScreen(), const ['own_cash.view', 'orders.pickup.view'], (r) async {
      if (r.url.path == '/api/v1/cash-sessions/current') return j(200, {'session': _session});
      return j(404, {});
    });
    expect(find.text('CAIXA ABERTO'), findsOneWidget);
    expect(find.text('Fundo de abertura'), findsOneWidget);
    expect(find.text('R\$ 100,00'), findsOneWidget);
    expect(find.text('Entradas em dinheiro'), findsOneWidget);
    expect(find.text('R\$ 75,00'), findsOneWidget);
    expect(find.text('Saídas da gaveta'), findsOneWidget);
    expect(find.text('Sangrias, devoluções e gastos'), findsOneWidget);
    expect(find.text('R\$ 165,00'), findsOneWidget);
    expect(find.textContaining('Outros meios'), findsOneWidget);
    expect(find.text('Registrar recebimento num pedido'), findsOneWidget);
    expect(find.text('Fechamento'), findsOneWidget);
  });

  testWidgets('meus registros: o período vai ao servidor (from inclusivo, to exclusivo) e "Todos" tira o filtro', (tester) async {
    final calls = <Uri>[];
    await login(tester, (_) => const ActivityScreen(), const ['own_cash.view', 'audit.view'], (http.Request r) async {
      if (r.url.path == '/api/v1/audit-events') {
        calls.add(r.url);
        return j(200, {'items': [
          {'id': 'a1', 'occurred_at': '2026-11-24T12:00:00Z', 'actor_name': 'Balconista Fictícia', 'actor_kind': 'USER',
            'client_id': 'engenheiro-retirada', 'action': 'cash.open', 'entity_type': 'cash_session', 'result': 'SUCCESS'},
        ], 'next_cursor': null});
      }
      return j(404, {});
    });
    expect(calls.single.queryParameters.containsKey('from'), isFalse); // padrão: sem esconder nada
    expect(find.textContaining('Balconista Fictícia'), findsOneWidget);
    await tester.tap(find.text('Hoje'));
    await tester.pumpAndSettle();
    final today = isoDate(todaySaoPaulo());
    expect(calls.last.queryParameters['from'], today);
    expect(calls.last.queryParameters['to'], isoDate(todaySaoPaulo().add(const Duration(days: 1))));
    await tester.tap(find.text('7 dias'));
    await tester.pumpAndSettle();
    expect(calls.last.queryParameters['from'], isoDate(todaySaoPaulo().subtract(const Duration(days: 6))));
    await tester.tap(find.text('Todos'));
    await tester.pumpAndSettle();
    expect(calls.last.queryParameters.containsKey('from'), isFalse);
  });

  testWidgets('Mais da Retirada: "Meus registros" só com audit.view (o servidor nega a lista sem ela)', (tester) async {
    await login(tester, (_) => const CounterMoreScreen(), const ['customers.view', 'inventory.stock.view'], (r) async => j(404, {}));
    expect(find.text('Atendimento'), findsOneWidget);
    expect(find.text('Consulta de estoque'), findsOneWidget);
    expect(find.text('Meus registros'), findsNothing);
    expect(find.text('Minha conta'), findsOneWidget);
  });
}
