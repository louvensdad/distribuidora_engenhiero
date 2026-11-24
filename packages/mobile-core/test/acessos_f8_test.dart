import 'package:engenheiro_core/engenheiro_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'app_test.dart' show j;
import 'patrao_test.dart' show loginOwner, scrollTo;

/// Redesign v2, Fase 8 (ADR-036): Equipe, Mapa de acessos (prévia) e o que mudou no histórico.
void main() {
  test('o que mudou: antes → depois e campos com nome legível; sensível continua mascarado', () {
    expect(changeRows({'before': 'ACTIVE', 'after': 'DISABLED'}), [('Antes → depois', 'ACTIVE → DISABLED')]);
    final rows = changeRows({'odometer': '135', 'cash_declared': '75.00', 'complete': true, 'bank_data': '•••'});
    expect(rows, containsAll([('Odômetro', '135'), ('Dinheiro entregue', 'R\$ 75,00'), ('Completa', 'sim'), ('bank data', '•••')]));
  });

  testWidgets('equipe: busca por nome e filtro de bloqueadas sobre a lista do servidor; tocar abre o mapa', (tester) async {
    await loginOwner(tester, (_) => const PeopleAccessScreen(), const ['users.view', 'permissions.view'], (http.Request r) async {
      if (r.url.path == '/api/v1/users') {
        return j(200, {'items': [
          {'id': 'u2', 'display_name': 'Ana Balcão', 'status': 'ACTIVE', 'sector': 'RETIRADA', 'role_template': 'BALCAO',
            'admin': false, 'branch': 'Matriz', 'version': 1},
          {'id': 'u3', 'display_name': 'Bruno Motorista', 'status': 'DISABLED', 'sector': 'ENTREGAS', 'role_template': 'MOTORISTA',
            'admin': false, 'branch': 'Matriz', 'version': 1},
        ], 'next_cursor': null});
      }
      return j(404, {});
    });
    expect(find.text('Buscar, filtrar e conferir'), findsOneWidget);
    expect(find.text('Ana Balcão'), findsOneWidget);
    expect(find.text('BLOQUEADA'), findsOneWidget);
    expect(find.text('Adicionar funcionário'), findsNothing); // sem users.edit_draft
    await tester.tap(find.text('Bloqueadas'));
    await tester.pumpAndSettle();
    expect(find.text('Ana Balcão'), findsNothing);
    expect(find.text('Bruno Motorista'), findsOneWidget);
    await tester.tap(find.text('Todas'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Buscar nome'), 'ana');
    await tester.pumpAndSettle();
    expect(find.text('Bruno Motorista'), findsNothing);
    expect(find.text('1 de 2 pessoa(s). O servidor nega tudo que não estiver concedido; a mudança vale na próxima ação da pessoa.'),
        findsOneWidget);
  });

  testWidgets('mapa de acessos: pessoa, aplicativos e prévia do acesso (permitido, bloqueado, campos sensíveis)', (tester) async {
    await loginOwner(tester, (_) => const AccessEditorScreen(userId: 'u2'),
        const ['permissions.view', 'permissions.edit_draft', 'orders.pickup.view', 'orders.pickup.create', 'users.view'],
        (http.Request r) async {
      if (r.url.path == '/api/v1/users/u2/access-policy') {
        return j(200, {
          'user': {'id': 'u2', 'display_name': 'Ana Balcão', 'status': 'ACTIVE', 'sector': 'RETIRADA', 'role_template': 'BALCAO',
            'admin': false, 'branch': 'Matriz', 'version': 7},
          'clients': ['engenheiro-retirada'],
          'grants': [
            {'resource': 'orders.pickup', 'action': 'view', 'scope': 'BRANCH', 'effect': 'ALLOW', 'max_amount': null, 'expires_at': null},
            {'resource': 'orders.pickup', 'action': 'create', 'scope': 'ORGANIZATION', 'effect': 'DENY', 'max_amount': null,
              'expires_at': null},
          ],
          'fields': [{'field': 'delivery_address', 'effect': 'ALLOW'}],
        });
      }
      return j(404, {});
    });
    expect(find.text('MAPA DE ACESSOS · ESCOLHIDO A DEDO'), findsOneWidget);
    expect(find.text('Ana Balcão'), findsOneWidget);
    expect(find.text('App Engenheiro Retirada'), findsWidgets);
    await scrollTo(tester, find.text('Prévia do acesso'));
    expect(find.text('✓ Pedidos de retirada · Ver (Da unidade)'), findsOneWidget);
    expect(find.text('✕ Pedidos de retirada · Cadastrar (bloqueado)'), findsOneWidget);
    expect(find.text('Campos sensíveis visíveis: Endereço de entrega'), findsOneWidget);
  });
}
