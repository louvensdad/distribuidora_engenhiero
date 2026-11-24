import 'package:engenheiro_core/engenheiro_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'accounting_test.dart' show confirmSheet, login, tax;
import 'app_test.dart' show j;

/// Redesign v2, Fase 6 (ADR-036): app Contador — guias com "Buscar, filtrar e conferir", agenda e Mais.
void main() {
  testWidgets('guias e impostos: busca por tributo e filtro de pendentes sobre o que o servidor devolveu', (tester) async {
    await login(tester, (_) => const TaxesScreen(), const ['taxes.view'], (r) async {
      if (r.url.path == '/api/v1/tax-obligations') {
        return j(200, {'items': [
          {...tax('SUBMITTED'), 'id': 'g1'},
          {...tax('PAID'), 'id': 'g2', 'kind': 'ISS', 'description': 'ISS de serviços'},
        ]});
      }
      return j(404, {});
    });
    expect(find.text('Buscar, filtrar e conferir'), findsOneWidget);
    expect(find.text('DAS · 11/2026'), findsOneWidget);
    expect(find.text('ISS · 11/2026'), findsOneWidget);
    expect(find.text('Preparar guia'), findsNothing); // sem taxes.create
    await tester.tap(find.text('Pendentes'));
    await tester.pumpAndSettle();
    expect(find.text('ISS · 11/2026'), findsNothing); // paga não é pendente
    await tester.tap(find.text('Todas'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'iss');
    await tester.pumpAndSettle();
    expect(find.text('DAS · 11/2026'), findsNothing);
    expect(find.text('ISS · 11/2026'), findsOneWidget);
  });

  testWidgets('agenda sem pendências: "Tudo em dia", sem inventar contagens', (tester) async {
    await login(tester, (_) => const AccountantAgendaScreen(), const ['taxes.view', 'taxes.create'], (r) async {
      if (r.url.path == '/api/v1/tax-obligations') return j(200, {'items': [{...tax('PAID')}]});
      return j(404, {});
    });
    expect(find.text('ROTINA CONTÁBIL'), findsOneWidget);
    expect(find.text('Tudo em dia'), findsOneWidget);
    expect(find.text('Nenhuma guia pendente'), findsOneWidget);
    expect(find.text('Preparar guia'), findsOneWidget);
  });

  testWidgets('Mais do contador: Documentos com documents.view, Minha atividade só com audit.view', (tester) async {
    await login(tester, (_) => const AccountantMoreScreen(), const ['taxes.view', 'documents.view'], (r) async => j(404, {}));
    expect(find.text('Documentos'), findsOneWidget);
    expect(find.text('Minha atividade'), findsNothing);
    expect(find.text('Minha conta'), findsOneWidget);
  });

  testWidgets('folha: "Enviar ao patrão" mostra proventos, descontos, líquido e encargos do servidor e só envia ao confirmar',
      (tester) async {
    final posts = <http.Request>[];
    var run = {'id': 'r1', 'competence': '2026-10-01', 'description': 'Folha mensal', 'pay_date': '2026-11-05', 'state': 'DRAFT',
      'source': 'IMPORT', 'totals': {'earnings': '5300.00', 'benefits': '580.00', 'deductions': '477.00', 'employer_charges': '424.00',
        'net_pay': '4823.00', 'company_cost': '6304.00', 'people': 2},
      'rubrics': [], 'people': null, 'decided_by_name': null, 'decided_note': null, 'version': 1};
    await login(tester, (_) => const PayrollScreen(), const ['payroll.view', 'payroll.create', 'payroll.request'], (r) async {
      if (r.method == 'POST') {
        posts.add(r);
        run = {...run, 'state': 'SUBMITTED', 'version': 2};
        return j(200, run);
      }
      if (r.url.path == '/api/v1/payroll-runs') return j(200, {'items': [run]});
      return j(404, {});
    });
    await tester.scrollUntilVisible(find.text('Enviar ao patrão'), 300,
        scrollable: find.descendant(of: find.byType(PayrollScreen), matching: find.byType(Scrollable)).first);
    expect(find.textContaining('Descontos R\$ 477,00'), findsOneWidget);
    expect(find.textContaining('Líquido R\$ 4.823,00'), findsOneWidget);
    final send = find.widgetWithText(FilledButton, 'Enviar ao patrão');
    await tester.ensureVisible(send);
    await tester.pumpAndSettle();
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(posts, isEmpty);
    expect(find.text('Conferir folha'), findsOneWidget);
    expect(find.text('R\$ 4.823,00'), findsOneWidget);
    await confirmSheet(tester, 'Enviar ao patrão');
    expect(posts.single.url.path, '/api/v1/payroll-runs/r1/submit');
  });
}
