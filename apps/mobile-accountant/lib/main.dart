import 'package:engenheiro_core/engenheiro_core.dart';
import 'package:material_ui/material_ui.dart';

/// Engenheiro Contábil (br.com.engenheiro.contabil): guias, folha, notas e documentos.
/// Sem dashboard, vendas totais, lucro ou saldo geral por padrão.
final config = AppConfig(
  appName: 'Engenheiro Contábil',
  applicationId: 'br.com.engenheiro.contabil',
  clientId: 'engenheiro-contabil',
  audienceDescription: 'Contador e auxiliares autorizados',
  // Redesign v2 (ADR-036, Fase 6): Minha agenda, Guias e impostos, Folha, Notas fiscais e Mais (Documentos e a
  // própria atividade). Cada aba depende só de capacidades do servidor; rótulo curto na barra.
  destinations: [
    Destination(id: 'agenda', label: 'Minha agenda', shortLabel: 'Agenda', icon: 'clock',
        anyOf: const ['taxes.view', 'payroll.view', 'invoices.view', 'documents.view'],
        builder: (_) => const AccountantAgendaScreen()),
    Destination(id: 'guias', label: 'Guias e impostos', shortLabel: 'Guias', icon: 'tax', anyOf: const ['taxes.view'],
        builder: (_) => const TaxesScreen()),
    Destination(id: 'folha', label: 'Folha', icon: 'wallet', anyOf: const ['payroll.view'], builder: (_) => const PayrollScreen()),
    Destination(id: 'notas', label: 'Notas fiscais', shortLabel: 'Notas', icon: 'invoice', anyOf: const ['invoices.view'],
        builder: (_) => const InvoicesScreen()),
    Destination(id: 'mais', label: 'Mais', icon: 'settings',
        anyOf: const ['taxes.view', 'payroll.view', 'invoices.view', 'documents.view'],
        builder: (_) => const AccountantMoreScreen()),
  ],
);

void main() => runApp(EngenheiroApp(config: config));
