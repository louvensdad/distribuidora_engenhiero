import 'dart:convert';
import 'dart:typed_data';
import 'package:engenheiro_core/engenheiro_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show j;
import 'patrao_test.dart' show loginOwner, scrollTo;

/// Redesign v2, Fase 2 (ADR-036): as cinco abas do patrão com os números do servidor, sem número inventado.
/// Valores dos prints de novembro de 2026: 3382,50 − 1353,00 − 14391,05 − 763,31 = −13124,86.
const _caps = ['reports.view', 'goals.view', 'audit.view', 'ai.view', 'reports.export', 'reports.print'];

Map<String, dynamic> _overview({List<String> hidden = const []}) => {
      'label': 'novembro de 2026',
      'hidden': hidden,
      'source': 'LIVE',
      'formula': 'Resultado = receita líquida − CMV − despesas − perdas',
      'result': {
        'net_revenue': '3382.50',
        'cogs': hidden.contains('cogs') ? null : '1353.00',
        'expenses_total': '14391.05',
        'losses': hidden.contains('losses') ? null : '763.31',
        'profit': hidden.contains('profit') ? null : '-13124.86',
      },
      'chart': [
        {'key': 'net_revenue', 'label': 'Vendas', 'amount': '3382.50'},
        {'key': 'cogs', 'label': 'CMV', 'amount': '1353.00'},
        {'key': 'expenses_total', 'label': 'Despesas', 'amount': '14391.05'},
        {'key': 'losses', 'label': 'Perdas', 'amount': '763.31'},
      ],
      'expenses': [
        {'key': 'PESSOAL', 'label': 'Pessoal', 'amount': '6124.00', 'accounts': []},
        {'key': 'COMBUSTIVEL', 'label': 'Combustível', 'amount': '8267.05', 'accounts': []},
      ],
      'drill': [],
    };

Future<http.Response> _server(http.Request r, {List<String> hidden = const [], List<String>? seen}) async {
  seen?.add('${r.url.path}?${r.url.query}');
  switch (r.url.path) {
    case '/api/v1/approvals':
      return j(200, {
        'items': [for (var i = 0; i < 44; i++) {'kind': 'EXPENSE', 'sector': i < 43 ? 'COUNTER' : 'DELIVERY', 'id': 'a$i'}],
        'sectors': [
          {'sector': 'COUNTER', 'pending': 43},
          {'sector': 'DELIVERY', 'pending': 1},
        ],
      });
    case '/api/v1/reports/overview':
      return j(200, _overview(hidden: hidden));
    case '/api/v1/branches':
      return j(200, {'items': [{'id': 'b1', 'name': 'Matriz', 'status': 'ACTIVE'}]});
    case '/api/v1/reports/overview/export':
      return http.Response.bytes(utf8.encode('a;b'), 200, headers: {'content-type': 'text/csv'});
    case '/api/v1/goals':
      return j(200, {
        'items': [
          {'id': 'g1', 'title': 'Vendas do mês', 'state': 'ACTIVE', 'metric': 'NET_REVENUE', 'target': '5000.00',
            'progress': {'percent': '67.65'}},
        ],
      });
    case '/api/v1/audit-events':
      return j(200, {
        'items': r.url.queryParameters['sector'] == 'COUNTER'
            ? [
                {'occurred_at': '2026-11-24T12:00:00Z', 'actor_name': 'Balcão Exemplo', 'action': 'order.create',
                  'entity_type': 'order', 'entity_id': '0193a000-0000-7000-8000-000000000001', 'client_id': 'engenheiro-retirada'},
              ]
            : [],
        'next_cursor': null,
      });
    case '/api/v1/ai/status':
      return j(200, {'answers_with': 'INTERNO', 'message': 'Sem chave de IA: responde o assistente interno.', 'can_configure': true});
    case '/api/v1/ai/questions':
      return j(200, {'items': []});
  }
  return j(404, {'status': 404, 'code': 'NOT_FOUND'});
}

List<Destination> _tabs() => [
      Destination(id: 'inicio', label: 'Início', icon: 'home', builder: (c) => OwnerHomeScreen(openApprovals: () {})),
      Destination(id: 'central', label: 'Central', icon: 'dashboard', builder: (_) => const OwnerCentralScreen(enter: {
            'COUNTER': [('Pedidos', Text('tela de pedidos')), ('Estoque', Text('tela de estoque'))],
          })),
      Destination(id: 'relatorios', label: 'Relatórios', icon: 'report', builder: (_) => const OwnerReportsHub()),
      Destination(id: 'ia', label: 'IA', icon: 'ai', builder: (_) => const OwnerAiScreen()),
    ];

void main() {
  testWidgets('Início: vendas, meta, despesas, resultado, CMV e perdas dos prints; 44 aprovações; Ver relatórios troca de aba',
      (tester) async {
    await loginOwner(tester, (_) => const SizedBox(), _caps, (r) => _server(r), destinations: _tabs());
    expect(find.text('R\$ 3.382,50'), findsOneWidget);
    expect(find.textContaining('67,65% de R\$ 5.000,00'), findsOneWidget);
    expect(find.text('R\$ 14.391,05'), findsOneWidget);
    expect(find.text('−R\$ 13.124,86'), findsOneWidget);
    expect(find.text('R\$ 1.353,00'), findsOneWidget);
    expect(find.text('R\$ 763,31'), findsOneWidget);
    await scrollTo(tester, find.text('Decisões esperando você'));
    expect(find.text('44'), findsOneWidget);
    await scrollTo(tester, find.text('Ver relatórios'));
    await tester.tap(find.text('Ver relatórios'));
    await tester.pumpAndSettle();
    expect(find.text('Resultado do período'), findsOneWidget); // aba Relatórios aberta, sem empilhar tela
    expect(find.byType(BackButton), findsNothing);
  });

  testWidgets('Central: um cartão por setor com pendências reais e último movimento; detalhe abre o setor', (tester) async {
    await loginOwner(tester, (_) => const SizedBox(), _caps, (r) => _server(r), destinations: _tabs());
    await tester.tap(find.text('Central').last);
    await tester.pumpAndSettle();
    expect(find.text('Abrir setor'), findsWidgets);
    expect(find.text('43 decisões no setor'), findsOneWidget);
    await scrollTo(tester, find.textContaining('Balcão Exemplo'));
    expect(find.textContaining('Balcão Exemplo'), findsOneWidget);
    await scrollTo(tester, find.text('1 decisão no setor'));
    expect(find.text('1 decisão no setor'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, 2000));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retirada e fornecedores'));
    await tester.pumpAndSettle();
    expect(find.text('Abrir pedidos'), findsOneWidget);
    expect(find.text('Estoque'), findsOneWidget);
    expect(find.text('Histórico do setor (filtrar pessoa)'), findsOneWidget);
  });

  testWidgets('Central sem histórico: não chama a trilha de auditoria e não inventa movimento', (tester) async {
    final seen = <String>[];
    await loginOwner(tester, (_) => const OwnerCentralScreen(), const [], (r) => _server(r, seen: seen), admin: false);
    expect(seen.where((p) => p.startsWith('/api/v1/audit-events')), isEmpty);
    expect(find.textContaining('Último:'), findsNothing);
  });

  testWidgets('Relatórios: resultado, gráfico 3D com 2D, tabela e exportação no mesmo endpoint do site', (tester) async {
    final seen = <String>[];
    accountingFileSaver = ({required String fileName, required Uint8List bytes, required String mime}) async => true;
    await loginOwner(tester, (_) => const OwnerReportsHub(), _caps, (r) => _server(r, seen: seen));
    expect(find.text('3D'), findsOneWidget);
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    expect(find.text('2D'), findsOneWidget);
    expect(find.text('Prejuízo no período'), findsOneWidget);
    expect(find.text('−R\$ 13.124,86'), findsOneWidget); // destaque
    await scrollTo(tester, find.text('Vendas líquidas'));
    expect(find.text('−R\$ 13.124,86'), findsWidgets); // e tabela
    await scrollTo(tester, find.text('Prejuízo'));
    expect(find.text('Prejuízo'), findsOneWidget); // linha da tabela
    await scrollTo(tester, find.text('Exportar'));
    await tester.tap(find.text('Exportar'));
    await tester.pumpAndSettle();
    // Redesign v2 (desenho patrao-exportar): período, unidade e formato; prévia antes do arquivo.
    expect(find.text('Exportar relatório'), findsOneWidget);
    await tester.tap(find.text('PDF'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CSV').last);
    await tester.pumpAndSettle();
    expect(seen.where((p) => p.startsWith('/api/v1/reports/overview/export')), isEmpty);
    await tester.tap(find.text('Gerar prévia'));
    await tester.pumpAndSettle();
    expect(seen.where((p) => p.startsWith('/api/v1/reports/overview/export')), isEmpty); // prévia não baixa
    await scrollTo(tester, find.text('Confere: a soma das categorias é igual ao total de despesas.'));
    expect(find.text('R\$ 8.267,05'), findsOneWidget);
    await scrollTo(tester, find.text('Exportar arquivo (CSV)'));
    await tester.tap(find.text('Exportar arquivo (CSV)'));
    await tester.pumpAndSettle();
    expect(seen.any((p) => p.startsWith('/api/v1/reports/overview/export?') && p.contains('format=csv') && p.contains('period=MONTH')), isTrue);
  });

  testWidgets('Relatórios com custo oculto pela permissão: "oculto", sem exportar sem permissão', (tester) async {
    await loginOwner(tester, (_) => const OwnerReportsHub(), ['reports.view'],
        (r) => _server(r, hidden: ['cogs', 'losses', 'profit']), admin: false);
    expect(find.text('oculto'), findsWidgets);
    expect(find.textContaining('13.124,86'), findsNothing);
    await scrollTo(tester, find.text('Ranking de clientes'));
    expect(find.text('Exportar'), findsNothing);
    expect(find.text('Metas'), findsNothing);
  });

  // Critério 5 do pacote: sem corte nem sobreposição em 320, 390, 768 e 1440 (overflow do Flutter falha o teste).
  for (final w in [320.0, 390.0, 768.0, 1440.0]) {
    testWidgets('quatro abas sem estouro em ${w.toInt()} dp', (tester) async {
      await loginOwner(tester, (_) => const SizedBox(), _caps, (r) => _server(r), destinations: _tabs(), size: Size(w, 900));
      for (final tab in ['Central', 'Relatórios', 'IA', 'Início']) {
        await tester.tap(find.text(tab).last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$tab em ${w.toInt()} dp');
      }
    });
  }
}
