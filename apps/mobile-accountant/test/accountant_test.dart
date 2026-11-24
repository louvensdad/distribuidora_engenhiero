import 'package:flutter_test/flutter_test.dart';
import 'package:contabil/main.dart';

void main() {
  test('Contábil não oferece dashboard, relatórios, caixa geral nem aprovação', () {
    final caps = config.destinations.expand((d) => d.anyOf);
    for (final c in caps) {
      expect(c, isNot(anyOf(startsWith('dashboard'), startsWith('reports'), startsWith('company_cash'), endsWith('.approve'))));
    }
  });

  test('redesign v2: Minha agenda, Guias e impostos, Folha, Notas fiscais e Mais; Documentos no Mais', () {
    expect([for (final d in config.destinations) d.label], ['Minha agenda', 'Guias e impostos', 'Folha', 'Notas fiscais', 'Mais']);
    expect([for (final d in config.destinations) d.navLabel], ['Agenda', 'Guias', 'Folha', 'Notas', 'Mais']);
    bool can(String c) => const ['documents.view'].contains(c);
    final visible = [for (final d in config.destinations) ?d.resolve(can)];
    expect([for (final d in visible) d.id], ['agenda', 'mais']); // só documentos: agenda e Mais
  });
}
