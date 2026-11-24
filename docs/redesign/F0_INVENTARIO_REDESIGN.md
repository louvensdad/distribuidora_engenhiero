# Redesign v2 — Fase 0: inventário

Data: 24/11/2026. Pacote de origem: `Engenheiro_Design_Completo` (102 telas, `catalogo.json`, `PROMPT_MESTRE.md`,
`FASES.md`), entregue pelo responsável. A prévia do pacote foi conferida no Chrome antes deste inventário (102 telas
em 320, 390, 768 e 1360 px, axe-core WCAG 2.1 AA sem violações, depois das correções registradas no
`VALIDACAO_DO_PACOTE.md` do próprio pacote).

Critério da fase (FASES.md do pacote): "nenhuma função existente esquecida". Este documento liga cada tela do
catálogo ao que já existe e lista o que existe hoje e o pacote não desenha. Não altera código.

Legenda: **EXISTE** = tela/rota implementada e validada (F14/F17); **PARCIAL** = a capacidade existe, mas dentro de
outra tela ou sem a forma que o pacote pede; **NOVA** = não existe e depende de contrato ainda não definido.

## 1. Divergências com a especificação vigente (decisão do responsável, ver ADR-036)

| Tema | Especificação vigente (`docs/especificacao/design/01_DIRECAO_VISUAL.md`) | Pacote de redesign |
|---|---|---|
| Tema | Escuro: fundo `#09131C`, superfície `#11232F`, verde `#B3F18A`, ciano `#67D7E8` | Claro: fundo `#f4f6f2`, superfície branca, floresta `#183e2b`, verde `#256848`, lima `#c2ef87` |
| Fonte | Manrope (títulos) e DM Sans (corpo), distribuídas localmente | `system-ui` |
| Toque mínimo | 44 × 44 | 48 × 48 (`minTouch`) |
| Abas Retirada | Atendimento, Pedidos, Fornecedores, Estoque, Caixa | Meu turno, Pedidos, Meu caixa, Receber fornecedor, Mais |
| Abas Entregas | Pedidos, Viagens, Veículos, Caixa, Clientes | Minha operação, Minha viagem, Entregas, Meu veículo, Mais |
| Abas Contador | Agenda, Guias, Folha, Notas, Documentos | Minha agenda, Guias e impostos, Folha, Notas fiscais, Mais |
| Abas Patrão | Início, Central, Relatórios, IA, Mais | igual |
| Web | 7 abas com subabas (Visão geral, Vendas, Operação, Financeiro, Relatórios, Inteligência, Equipe) | Barra lateral com 16 itens (Visão geral, Central, Pedidos, Clientes, Fornecedores, Estoque, Entregas, Frota, Financeiro, Contabilidade, Relatórios, Equipe, Acessos, Histórico, IA, Configurações) |
| Gráfico 3D | Colunas extrudadas, versão 2D e tabela | igual (o pacote repete a regra) |

Regras de negócio, permissões e segurança do pacote (`REGRAS_E_VALIDACAO.md`, `PROMPT_MESTRE.md`) não contradizem a
especificação: servidor como autoridade, negar por padrão, aprovar ≠ pagar, Pix comprovado só com integração ou
conferência, emissão fiscal só com retorno do provedor, sem dupla contagem.

## 2. Patrão (36 telas) — `apps/mobile-owner`, `packages/mobile-core/lib/src/screens/owner/`

| Tela do pacote | Implementação atual | Estado |
|---|---|---|
| inicio (Início) | `OwnerHomeScreen` (reports.dart) | EXISTE |
| central | `OwnerCentralScreen` (central.dart) | EXISTE |
| relatorios | `OwnerReportsHub` (reports.dart) | EXISTE |
| ia | `OwnerAiScreen` (ai.dart) | EXISTE |
| mais | `ModulesScreen` (apps/mobile-owner/lib/main.dart) | EXISTE |
| aprovacoes | `ApprovalsScreen` (approvals.dart) | EXISTE |
| pedidos | `OwnerOrdersScreen` (operation.dart) | EXISTE |
| pedido | `OwnerOrderScreen` | EXISTE |
| novo-pedido | `NewOrderScreen` (orders_screens.dart) | EXISTE |
| clientes | `PartiesScreen` (operation.dart) | EXISTE |
| estoque | `OwnerStockScreen` | EXISTE |
| recebimentos | `ReceiptsScreen` (inventory_screens.dart) | EXISTE |
| fornecedores | `PartiesScreen` | EXISTE |
| perdas | `LossesScreen` | EXISTE |
| financeiro | `FinanceHubScreen` (finance.dart) | EXISTE |
| despesas (Despesas por categoria) | `ExpensesScreen` + `CategoriesScreen` (reports.dart) | EXISTE |
| lancamento (Novo lançamento) | formulário dentro de `ExpensesScreen` (`FormScreen`, kit.dart) | PARCIAL: não é tela própria |
| contas (Pagar e receber) | `PayablesScreen`, `PayableScreen`, `ReceivablesScreen` | EXISTE (duas telas) |
| caixas | `AccountsScreen`, `StatementScreen`, `TransfersScreen` | EXISTE |
| frota | `FleetScreen` | EXISTE |
| viagens | `OwnerTripsScreen`, `OwnerTripScreen` | EXISTE |
| veiculo | `OwnerVehicleScreen` | EXISTE |
| contabilidade | `AccountingHubScreen` (apps/mobile-owner/lib/main.dart) | EXISTE |
| impostos | `OwnerTaxesScreen` | EXISTE |
| folha | `OwnerPayrollScreen` | EXISTE |
| notas | `InvoicesScreen` (accounting_screens.dart) | EXISTE |
| documentos | `AccountingDocumentsScreen` | EXISTE |
| equipe | `TeamHubScreen`, `EmployeesScreen`, `EmployeeScreen` (team.dart) | EXISTE |
| acessos | `PeopleAccessScreen`, `AccessEditorScreen` | EXISTE |
| historico | `HistoryScreen`, `AuditEventScreen` (central.dart) | EXISTE |
| metas | `GoalsAdminScreen` (reports.dart) | EXISTE |
| exportar | exportação CSV/PDF/XLSX existe no site (`ReportPage.tsx`, `GET /api/v1/reports/overview/export`); no app, só CSV de aprovações e folha | PARCIAL: sem tela de exportação no app |
| configuracoes | não há tela; ajustes estão espalhados (Unidades, Integrações, IA) | NOVA: escopo a definir |
| configurar-ia | `AiSettingsScreen` (ai.dart) | EXISTE |
| notificacoes | não há módulo de notificações no app nem na API | NOVA: precisa de contrato e provedor de push (sem provedor = NÃO CONFIGURADO) |
| perfil (Minha conta) | `AccountScreen` (engenheiro_app.dart) | EXISTE |

## 3. Web (38 telas) — `apps/web-admin/src`

| Tela do pacote | Rota atual | Estado |
|---|---|---|
| visao-geral, inicio | `/overview` (`OverviewPage`) | EXISTE |
| operacao | `/operation/*` (grupo de subabas) | EXISTE como grupo |
| central | `/overview/sectors` (`SectorsPage`) | EXISTE |
| relatorios | `/reports` (`ReportPage`) | EXISTE |
| ia, configurar-ia | `/intelligence` (`AiPage`, `SettingsPanel`) | EXISTE |
| mais | não se aplica ao web (barra lateral) | — |
| aprovacoes | `/overview/approvals` | EXISTE |
| pedidos, pedido, novo-pedido | `/sales/orders`, `/sales/orders/:id`, `/sales/orders/new` | EXISTE |
| clientes | `/sales/customers` | EXISTE |
| estoque, perdas | `/operation/stock` (perdas e ajustes na mesma página) | EXISTE (perdas sem rota própria) |
| recebimentos | `/operation/receipts`, `/new`, `/:id` | EXISTE |
| fornecedores | `/operation/suppliers` | EXISTE |
| financeiro | `/finance/*` (grupo) | EXISTE como grupo |
| despesas | `/finance/expenses`, `/reports/categories` | EXISTE |
| lancamento | formulário dentro de `/finance/expenses` | PARCIAL |
| contas | `/finance/payables`, `/finance/receivables` | EXISTE |
| caixas | `/finance/cash`, `/finance/my-cash` | EXISTE |
| frota, veiculo | `/operation/fleet`, `/operation/fleet/:id` | EXISTE |
| viagens | `/operation/trips`, `/operation/trips/:id` | EXISTE |
| contabilidade | sem página de grupo; guias, folha, notas e documentos ficam em `/finance/*` | PARCIAL: só agrupamento |
| impostos, folha, notas, documentos | `/finance/taxes`, `/finance/payroll`, `/finance/invoices`, `/finance/documents` | EXISTE |
| equipe | `/team/people`, `/team/employees`, `/team/positions`, `/team/absences` | EXISTE |
| acessos | `/team/access` | EXISTE |
| historico | `/team/audit` | EXISTE |
| metas | `/reports/goals` | EXISTE |
| exportar | exportação dentro de `/reports` | EXISTE (sem página própria) |
| configuracoes | não há | NOVA |
| notificacoes | não há | NOVA |
| perfil | menu de sessão do `Shell.tsx` | PARCIAL |

## 4. Retirada (9 telas) — `apps/mobile-counter`

| Tela do pacote | Implementação atual | Estado |
|---|---|---|
| inicio (Meu turno) | não há resumo do turno; aba inicial é Atendimento (`CustomersScreen`) | NOVA: compor com dados existentes (pedidos e caixa do turno) |
| pedidos | `OrdersScreen` | EXISTE |
| novo-pedido | `NewOrderScreen` | EXISTE |
| pedido | `OrderDetailScreen`, `OrderReceiptScreen` | EXISTE |
| caixa (Meu caixa) | `CashScreen` | EXISTE |
| fornecedores (Receber fornecedor) | `ReceiptsScreen`, `NewReceiptScreen`, `ReceiptDetailScreen` | EXISTE |
| estoque | `StockScreen` (hoje é aba; no pacote vai para Mais) | EXISTE |
| mais | não há | NOVA (menu) |
| historico | `ActivityScreen` | EXISTE |

## 5. Entregas (10 telas) — `apps/mobile-delivery`

| Tela do pacote | Implementação atual | Estado |
|---|---|---|
| inicio (Minha operação) | não há resumo; aba inicial é Pedidos | NOVA: compor com viagens atribuídas e caixa |
| viagem (Minha viagem) | `TripsScreen`, `TripDetailScreen` | EXISTE |
| entregas | `OrdersScreen(type: 'DELIVERY')` e paradas da viagem | EXISTE |
| entrega | `StopScreen` | EXISTE |
| pagamento | recebimento na parada (`StopScreen`, formas Dinheiro/Pix/Débito/Crédito/Transferência/A prazo) | PARCIAL: dentro da parada |
| veiculo | `VehiclesScreen`, `MaintenanceScreen` | EXISTE |
| combustivel | `FuelScreen` | EXISTE |
| ocorrencia | ocorrência na parada (`StopScreen`) | PARCIAL: dentro da parada |
| retorno | retorno e prestação de contas em `TripDetailScreen` | PARCIAL: dentro da viagem |
| mais | não há | NOVA (menu) |

## 6. Contador (9 telas) — `apps/mobile-accountant`

| Tela do pacote | Implementação atual | Estado |
|---|---|---|
| inicio (Minha agenda) | `AccountantAgendaScreen` | EXISTE |
| impostos | `TaxesScreen` | EXISTE |
| guia | `TaxDetailScreen`, `TaxFormScreen` | EXISTE |
| folha | `PayrollScreen`, `PayrollDetailScreen` | EXISTE |
| notas | `InvoicesScreen` | EXISTE |
| nota | `_InvoiceCard` (expandido na lista) | PARCIAL: sem tela de detalhe |
| documentos | `AccountingDocumentsScreen`, `AccountingDocumentDetailScreen`, `FulfillRequestScreen` (hoje é aba; no pacote vai para Mais) | EXISTE |
| atividade | `ActivityScreen` | EXISTE |
| mais | não há | NOVA (menu) |

## 7. Funções existentes que o pacote não desenha (não podem sumir)

O pacote diz que o web "compartilha o conjunto de funções do patrão" e o `PROMPT_RETOMADA.md` do repositório proíbe
remover recursos. Estas capacidades existem e precisam de lugar na navegação nova:

- **Patrão e web:** Produtos (`ProductsScreen`, `/operation/products`); Open Finance (`OpenFinanceScreen`,
  `/finance/open-finance`); Integrações (`IntegrationsScreen`, `/finance/integrations`); Cargos (`PositionsScreen`);
  Folgas e férias (`AbsencesScreen`); Unidades (`BranchesScreen`); Desempenho (`PerformanceScreen`); Ranking de
  clientes (`CustomerRankingScreen`, `/reports/customers`); Conciliação do período (`PilotReconciliationScreen`,
  `ClosingPage`); Resultado e fechamento (`ClosingScreen`, `/finance/closing`); Origem dos totais
  (`TotalsOriginScreen`, `LedgerLinesScreen`); Movimentos de estoque (`MovementsScreen`); Ajustes e contagem
  (`AdjustmentsScreen`); Busca (`OwnerSearchScreen`, `/search`); Meu caixa do dono (`CashScreen`).
- **Retirada:** Atendimento/cadastro de cliente (`CustomersScreen`, `NewCustomerScreen`), hoje primeira aba; no pacote
  não aparece. Pedido de desconto fora da alçada (ORD-06, ADR-033).
- **Entregas:** Despacho/organizar viagem da coordenação (`DispatchScreen`); Clientes (`CustomersScreen`); Caixa
  (`CashScreen`); Manutenção (`MaintenanceScreen`). O pacote desenha só o ponto de vista do motorista.
- **Todos os apps:** atualização automática (`live_changes.dart`, ADR-033), tela sem acesso (`NoAccessScreen`), sessão
  expirada, login com Google + 2 etapas (ADR-035).

## 8. Contratos ausentes (não inventar)

- **Notificações** (patrão e web): não há endpoint, tabela nem provedor de push. Sem contrato, a tela só pode mostrar
  NÃO CONFIGURADO.
- **Configurações** (patrão e web): o pacote não define o conteúdo. Proposta: tela-índice que reúne Unidades,
  Integrações, Configurar IA e Minha conta, sem endpoint novo.
- **Resumo do turno (Retirada) e da operação (Entregas):** dá para compor com os endpoints existentes de pedidos,
  caixa e viagens. Se for preciso um agregado no servidor, ele deve respeitar o escopo próprio de cada pessoa.

## 9. Ordem proposta a partir daqui

1. ~~Decisão do responsável sobre o ADR-036~~: tema claro adotado em 24/11/2026 (abas e barra lateral nas fases seguintes).
2. Fase 1 do pacote: tokens novos em `packages/mobile-design` e `apps/web-admin/src/styles/tokens.css`, componentes
   comuns e estados, com os testes atuais de widget/Vitest/Playwright passando e evidência em 320/390/768/1440 px.
3. Fases 2 a 9 do pacote, uma por vez, cada uma com evidência em `docs/evidence/`.
