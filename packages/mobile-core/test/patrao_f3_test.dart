import 'dart:convert';

import 'package:engenheiro_core/engenheiro_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show j;
import 'patrao_test.dart' show loginOwner, scrollTo;

/// Redesign v2, Fase 3 (ADR-036): operação e financeiro do patrão — origem dos totais e trilha de alterações.
const _caixa = {
  'id': 'c1', 'state': 'CLOSED', 'operator_name': 'Balcão Exemplo', 'branch': 'Matriz', 'opening_float': '100.00',
  'cash_in': '350.00', 'cash_out': '20.00', 'expected': '430.00', 'counted': '425.00', 'difference': '-5.00',
  'justification': 'Troco', 'opened_at': '2026-11-24T10:00:00Z', 'closed_at': '2026-11-24T18:00:00Z', 'version': 3,
};

void main() {
  testWidgets('Caixas de turno: lista do servidor, fechado espera conferência, detalhe com conferir', (tester) async {
    await loginOwner(tester, (_) => const CashSessionsScreen(), const [], (r) async {
      if (r.url.path == '/api/v1/cash-sessions') {
        return j(200, {'items': [_caixa, {..._caixa, 'id': 'c2', 'state': 'OPEN', 'closed_at': null, 'counted': null, 'difference': null}]});
      }
      return j(404, {});
    });
    expect(find.text('1 caixa fechado espera conferência'), findsOneWidget);
    expect(find.text('Balcão Exemplo · Fechado'), findsOneWidget);
    expect(find.text('Dif. −R\$ 5,00'), findsOneWidget);
    expect(find.textContaining('Entradas R\$ 350,00 · saídas R\$ 20,00'), findsWidgets);
    await tester.tap(find.text('Balcão Exemplo · Fechado'));
    await tester.pumpAndSettle();
    expect(find.text('Conferir caixa'), findsOneWidget); // admin
  });

  testWidgets('Despesas por categoria: total, subcategorias com o nome do servidor e categoria abre a lista filtrada', (tester) async {
    final seen = <String>[];
    await loginOwner(tester, (_) => const CategoriesScreen(), ['expenses.view'], (r) async {
      seen.add('${r.url.path}?${r.url.query}');
      if (r.url.path == '/api/v1/reports/categories') {
        return j(200, {
          'from': '2026-11-01', 'to': '2026-12-01', 'total': '14391.05',
          'categories': [{'key': 'ESTRUTURA', 'label': 'Estrutura', 'amount': '1500.00', 'accounts': []}],
          'subcategories': [{'category': 'ESTRUTURA', 'subcategory': 'Aluguel', 'amount': '1500.00', 'entries': 1}],
        });
      }
      if (r.url.path == '/api/v1/expenses') return j(200, {'items': [], 'next_cursor': null});
      return j(404, {});
    });
    expect(find.text('R\$ 14.391,05'), findsOneWidget);
    expect(find.textContaining('Aluguel R\$ 1.500,00 (1)'), findsOneWidget); // antes saía em branco
    await tester.tap(find.text('Estrutura'));
    await tester.pumpAndSettle();
    expect(seen.any((p) => p.startsWith('/api/v1/expenses?') && p.contains('category=ESTRUTURA')), isTrue);
  });

  testWidgets('Aprovações: busca recorta só o que o servidor devolveu', (tester) async {
    await loginOwner(tester, (_) => const ApprovalsScreen(), const [], (r) async => j(200, {
          'items': [
            {'kind': 'EXPENSE', 'sector': 'FINANCE', 'id': 'e1', 'title': 'Aluguel', 'requested_by': 'Ana', 'amount': '1500.00'},
            {'kind': 'LOSS', 'sector': 'COUNTER', 'id': 'l1', 'title': 'Cana quebrada', 'requested_by': 'Bia'},
          ],
          'sectors': [{'sector': 'FINANCE', 'pending': 1}, {'sector': 'COUNTER', 'pending': 1}],
        }));
    expect(find.text('Aluguel'), findsOneWidget);
    expect(find.text('Cana quebrada'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Pedido, solicitante ou motivo'), 'bia');
    await tester.pumpAndSettle();
    expect(find.text('Aluguel'), findsNothing);
    expect(find.text('Cana quebrada'), findsOneWidget);
  });

  testWidgets('Cliente: campo oculto não aparece, editar revisa e manda a versão, histórico do registro', (tester) async {
    final puts = <http.Request>[];
    final seen = <String>[];
    await loginOwner(tester, (_) => const PartiesScreen(kind: 'customers'), ['customers.view', 'customers.edit_draft'], (r) async {
      seen.add('${r.url.path}?${r.url.query}');
      if (r.method == 'PUT') {
        puts.add(r);
        return j(200, {'id': 'k1'});
      }
      if (r.url.path == '/api/v1/customers') {
        return j(200, {'items': [{'id': 'k1', 'name': 'Mercado Bom', 'contact': '(11) 9', 'status': 'ACTIVE'}], 'next_cursor': null});
      }
      if (r.url.path == '/api/v1/customers/k1') {
        return j(200, {'id': 'k1', 'name': 'Mercado Bom', 'contact': '(11) 9', 'status': 'ACTIVE', 'version': 7,
          'masked_fields': ['address', 'personal_document']});
      }
      if (r.url.path == '/api/v1/audit-events') return j(200, {'items': [], 'next_cursor': null});
      return j(404, {});
    }, admin: false);
    expect(find.text('Buscar, filtrar e conferir'), findsOneWidget);
    await tester.tap(find.text('Mercado Bom'));
    await tester.pumpAndSettle();
    expect(find.text('oculto'), findsNWidgets(2));
    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Contato'), '(11) 8');
    await tester.tap(find.widgetWithText(FilledButton, 'Revisar'));
    await tester.pumpAndSettle();
    expect(puts, isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, 'Salvar'));
    await tester.pumpAndSettle();
    expect(puts.single.headers['If-Match'], '"7"');
    expect(jsonDecode(puts.single.body), containsPair('contact', '(11) 8'));
    await scrollTo(tester, find.text('Histórico de alterações'));
    await tester.tap(find.text('Histórico de alterações'));
    await tester.pumpAndSettle();
    expect(seen.any((p) => p.startsWith('/api/v1/audit-events') && p.contains('entity_id=k1')), isTrue);
  });

  testWidgets('Estoque: físico, reservado e disponível do servidor; desconhecido fica "A consultar"', (tester) async {
    await loginOwner(tester, (_) => const OwnerStockScreen(), ['inventory.stock.view'], (r) async => j(200, {
          'totals': [{'base_unit': 'FEIXE', 'physical': '120', 'reserved': '20', 'available': '100', 'lost': null, 'products': 2}],
        }), admin: false);
    expect(find.text('Físico'), findsOneWidget);
    expect(find.text('100'), findsOneWidget);
    expect(find.text('A consultar'), findsOneWidget); // perdas sem valor: não vira zero
    expect(find.text('Receber cana'), findsNothing); // sem permissão de receber
  });

  test('estados do pedido do patrão seguem o contrato OrderState (nada sai cru)', () {
    for (final st in ['CONFIRMED', 'READY', 'PARTIALLY_FULFILLED', 'FULFILLED', 'CANCELLED']) {
      expect(ownerOrderStateLabels.containsKey(st), isTrue, reason: st);
    }
  });

  testWidgets('Pedidos: "Novo pedido" só com permissão de criar', (tester) async {
    await loginOwner(tester, (_) => const OwnerOrdersScreen(), ['orders.pickup.view'],
        (r) async => j(200, {'items': [], 'next_cursor': null}), admin: false);
    expect(find.text('Novo pedido'), findsNothing);
  });

  for (final w in [320.0, 1440.0]) {
    testWidgets('telas da fase 3 sem estouro em ${w.toInt()} dp', (tester) async {
      await loginOwner(tester, (_) => const FinanceHubScreen(), ['expenses.view', 'expenses.create', 'company_cash.view'],
          (r) async => j(200, {'items': [_caixa], 'next_cursor': null}), size: Size(w, 900));
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Caixas de turno'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
