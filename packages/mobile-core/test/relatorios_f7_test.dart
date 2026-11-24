import 'package:engenheiro_core/engenheiro_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'app_test.dart' show j;
import 'patrao_test.dart' show loginOwner, scrollTo;

/// Redesign v2, Fase 7 (ADR-036): metas pelo desenho (destaque, falta atingir, evolução) e conferência das categorias.
J _goal(String id, String state, {String metric = 'NET_REVENUE', String title = 'Vendas de novembro'}) {
  final today = isoDate(todaySaoPaulo());
  final start = '${today.substring(0, 8)}01';
  return {
    'id': id, 'metric': metric, 'metric_label': metric == 'NET_REVENUE' ? 'Receita líquida' : 'Quantidade vendida',
    'unit': metric == 'SOLD_QUANTITY' ? 'DUZIA' : null, 'period_kind': 'MONTH', 'period_start': start, 'period_end': '2099-12-31',
    'period_label': 'Novembro de 2026', 'target': metric == 'NET_REVENUE' ? '5000.00' : '400.000', 'title': title, 'notes': null,
    'state': state, 'cancel_reason': null, 'created_by_name': 'Patrão', 'created_at': '2026-11-01T12:00:00Z',
    'activated_by_name': state == 'ACTIVE' ? 'Patrão' : null, 'activated_at': state == 'ACTIVE' ? '2026-11-01T12:05:00Z' : null,
    'cancelled_by_name': null, 'cancelled_at': null, 'version': 2,
    'progress': state == 'ACTIVE' && metric == 'NET_REVENUE'
        ? {'realized': '3382.50', 'remaining': '1617.50', 'percent': '67.65', 'expected_by_now': '3833.33', 'days_elapsed': 23,
            'days_total': 30, 'status': 'BEHIND_PACE', 'formula': 'Realizado = receita líquida do período (mesmo cálculo do relatório)'}
        : null,
  };
}

const _caps = ['reports.view', 'goals.view', 'goals.create', 'goals.edit_draft'];

void main() {
  test('soma exata das categorias em centavos (sem double)', () {
    expect(sumCents(['6124.00', '8267.05']), sumCents(['14391.05']));
    expect(sumCents(['0.10', '0.20']), BigInt.from(30));
    expect(sumCents(['-1.5', '2']), BigInt.from(50));
    expect(sumCents(['abc']), isNull);
  });

  testWidgets('metas: destaque com %, realizado de meta e falta atingir do servidor; rascunho em cartão; evolução ao tocar',
      (tester) async {
    await loginOwner(tester, (_) => const GoalsAdminScreen(), _caps, (http.Request r) async {
      switch (r.url.path) {
        case '/api/v1/goals':
          return j(200, {'items': [_goal('g1', 'ACTIVE'), _goal('g2', 'DRAFT', metric: 'SOLD_QUANTITY', title: 'Dúzias da semana')]});
        case '/api/v1/goals/g1':
          return j(200, _goal('g1', 'ACTIVE'));
      }
      return j(404, {});
    });
    expect(find.text('67,65%'), findsOneWidget);
    expect(find.textContaining('R\$ 3.382,50 de R\$ 5.000,00'), findsOneWidget);
    expect(find.textContaining('falta atingir R\$ 1.617,50'), findsOneWidget);
    expect(find.text('Dúzias da semana'), findsOneWidget);
    expect(find.text('RASCUNHO'), findsOneWidget);
    expect(find.text('Meta 400 dúzias'), findsOneWidget); // sem zeros do decimal do servidor
    expect(find.text('Criar meta'), findsOneWidget);
    await tester.tap(find.text('67,65%'));
    await tester.pumpAndSettle();
    expect(find.text('Evolução da meta'), findsOneWidget);
    expect(find.text('R\$ 3.833,33'), findsOneWidget); // esperado até hoje
    expect(find.text('23 de 30'), findsOneWidget);
    expect(find.text('Abaixo do esperado'), findsOneWidget);
    await scrollTo(tester, find.text('Cancelar meta'));
    expect(find.text('Ativar meta'), findsNothing); // já ativa
  });

  testWidgets('criar meta passa pela revisão: nada é enviado antes de confirmar', (tester) async {
    final posts = <http.Request>[];
    await loginOwner(tester, (_) => const GoalsAdminScreen(), _caps, (http.Request r) async {
      if (r.method == 'POST') {
        posts.add(r);
        return j(201, _goal('g3', 'DRAFT'));
      }
      if (r.url.path == '/api/v1/goals') return j(200, {'items': []});
      return j(404, {});
    });
    expect(find.text('Nenhuma meta ativa agora'), findsOneWidget);
    await tester.tap(find.text('Criar meta'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Título *'), 'Vendas de dezembro');
    await tester.tap(find.text('Indicador *'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Receita líquida').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Início do período * (AAAA-MM-DD)'), '2026-12-01');
    await tester.enterText(find.widgetWithText(TextField, 'Meta *'), '6000');
    await scrollTo(tester, find.text('Revisar'));
    await tester.tap(find.text('Revisar'));
    await tester.pumpAndSettle();
    expect(find.text('Confira antes de gravar'), findsOneWidget);
    expect(posts, isEmpty);
    expect(find.text('Vendas de dezembro'), findsOneWidget);
    await tester.tap(find.text('Salvar'));
    await tester.pumpAndSettle();
    expect(posts.single.url.path, '/api/v1/goals');
  });
}
