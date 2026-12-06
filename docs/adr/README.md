# Registro de decisões (ADR)

As ADR-001 a ADR-012 vêm de `docs/especificacao/arquitetura/DECISOES_PROPOSTAS.md`. Na F00 foram verificadas
contra o ambiente real (`toolchain.lock.json`) e adotadas como ponto de partida. Não são aprovações do contador
ou de provedores; mudanças exigem novo ADR com o modelo `docs/especificacao/templates/ADR.md`.

| ADR | Decisão | Estado | Observação F00 |
|---|---|---|---|
| ADR-001 | Monólito modular Java | ADOTADA | Spring Boot 4.1.2 / Java 21 disponíveis |
| ADR-002 | Angular web e Flutter mobile | PARCIALMENTE SUBSTITUÍDA | Web → ADR-015 (React); mobile Flutter 3.50.0 instalado |
| ADR-003 | PostgreSQL + objeto privado | ADOTADA | postgres:18.6-alpine; armazenamento de objetos a definir (F07) |
| ADR-004 | OIDC + BFF web + PKCE móvel | ADOTADA | Keycloak 26.8.1 local; provedor de produção em D06/D09 |
| ADR-005 | Permissão por ação/campo/escopo | ADOTADA | Implementação em `services/api` módulo `identityaccess` |
| ADR-006 | Custo médio móvel | PROPOSTA | Confirmar com contador (D12) |
| ADR-007 | Reconhecimento no cumprimento | PROPOSTA | Confirmar com contador (D12) |
| ADR-008 | Outbox transacional | ADOTADA | Tabela na F01; publicação a partir da F04 |
| ADR-009 | IA de leitura com fontes | ADOTADA | Provedor NÃO CONFIGURADO (D13) |
| ADR-010 | Online primeiro | ADOTADA | |
| ADR-011 | Gráfico 3D extrudado + tabela | ADOTADA | F09 |
| ADR-012 | Quatro aplicações independentes | ADOTADA | Clients OIDC distintos no realm local |
| ADR-013 | Capacidade `permissions.edit_draft` = gestão de permissões | ADOTADA | Ver `ADR-013.md` |
| ADR-014 | Acesso a dados com Spring JDBC (sem ORM) na F01 | ADOTADA | Ver `ADR-014.md` |
| ADR-015 | Site em React + Vite (Node) em vez de Angular | ADOTADA (pedido do responsável) | Ver `ADR-015.md`; substitui a parte web da ADR-002 |
| ADR-016 | Regras de estoque da F03 (custo médio, frete, reservas, perdas, devoluções) | ADOTADA (validar com contador, D12) | Ver `ADR-016.md` |
| ADR-017 | Funções sem recurso no contrato (contas a pagar, unidades) só para administrador | ADOTADA (provisória) | Ver `ADR-017.md` |
| ADR-018 | Regras de pedido, pagamento e caixa da F04 | ADOTADA (validar D04/D12/D15) | Ver `ADR-018.md` |
| ADR-019 | Regras de frota, viagens, entregas, prestação e rateio da F05 | ADOTADA (validar com dono/contador) | Ver `ADR-019.md` |
| ADR-020 | Subledger financeiro gerencial da F06 (contas, competência, despesas, a pagar/receber, períodos) | ADOTADA (validar com dono/contador, D12) | Ver `ADR-020.md`; substitui ADR-017 para contas a pagar |
| ADR-021 | Funcionários (folgas, férias, desempenho por função) e Open Finance — pedido do responsável | ADOTADA (validar férias com o contador) | Ver `ADR-021.md` |
| ADR-022 | Guias, folha e central de documentos da F07 | ADOTADA (validar com o contador) | Ver `ADR-022.md` |
| ADR-023 | Notas fiscais e pagamentos por adaptador; BLOQUEADO sem provedor; sem emissão duplicada; avisos assinados | ADOTADA (integração real BLOQUEADA: D02/D03/D04) | Ver `ADR-023.md` |
| ADR-024 | Relatório canônico (fuso, escopo, campos ocultos), PDF/XLSX/CSV, gráficos 3D, metas e ranking por medida | ADOTADA (validar metas/política com dono e contador, D12) | Ver `ADR-024.md` |
| ADR-025 | Site integral do patrão: setores, central de aprovações, busca, histórico com origem, listas paginadas e sessão expirada sem perda | ADOTADA | Ver `ADR-025.md` |
| ADR-026 | App Retirada: funções por capacidade, resultado incerto sem confirmação local, meus pedidos por período, comprovante não fiscal, APK de homologação | ADOTADA (servidor HTTPS de homologação e chave de produção: F16) | Ver `ADR-026.md` |
| ADR-027 | Cadastro de funcionários e cargos (campos protegidos), conta de acesso opcional pelo provedor de identidade (NÃO CONFIGURADO sem credencial), desligamento bloqueia | ADOTADA (validar cargos/campos de RH com dono e contador) | Ver `ADR-027.md` |
| ADR-028 | App Contábil: histórico da decisão sem valores, guia devolvida corrigida no app, cancelamento da folha devolvida, transmitir só com permissão | ADOTADA | Ver `ADR-028.md` |
| ADR-029 | IA da gestão: provedor Claude (D13), 7 ferramentas somente leitura com a permissão do usuário, orçamento com reserva, cota diária e falha segura; mesma IA no site e no app Patrão | ADOTADA (chave e orçamento reais: responsável/F16) | Ver `ADR-029.md` |
| ADR-030 | Endurecimento e implantação: ambientes separados com guarda de produção, segredos fora do repositório, borda TLS, logs sanitizados, backup completo cifrado, implantação com rollback automático, vigia com alerta e releases Android só com chave do ambiente | ADOTADA (produção BLOQUEADA: D07 chave do titular, D09 infraestrutura/cofre/backup externo; comando de alerta a definir) | Ver `ADR-030.md` |
| ADR-031 | Aceite e piloto: conciliação do período (relatório × entregas, estoque, caixas e livro), administração do IdP fora da internet, provisionamento pela rede interna, ensaio do piloto com contas criadas pelo sistema | ADOTADA (piloto real e assinatura: cliente) | Ver `ADR-031.md` |
| ADR-032 | IA com DeepSeek (revê D13) e distribuição dos apps por APK direto assinado pela empresa, sem loja (revê D07); iOS configurado sem publicação | ADOTADA | Ver `ADR-032.md` |
| ADR-033 | Solicitação de desconto fora da alçada (aprovada por outra pessoa com alçada, antes de qualquer pagamento) e atualização automática das telas por marca de alteração a cada 3 s | ADOTADA (p95 2,51 s na homologação) | Ver `ADR-033.md` |
| ADR-034 | Chave e orçamento da IA cadastrados pelo dono (testada, cifrada, nunca devolvida) e assistente interno que responde sem IA externa, com as mesmas consultas e permissões | ADOTADA | Ver `ADR-034.md` |
| ADR-035 | Tela de login com a cara da Distribuidora (pt-BR) e "Entrar com Google" que só liga a conta existente pelo e-mail, sempre com código do autenticador depois | ADOTADA (cliente OAuth do Google: responsável) | Ver `ADR-035.md` |
| ADR-036 | Redesign v2: tema claro, toque de 48 px, novas abas de Retirada, Entregas e Contador e barra lateral no site, sem remover recursos | ADOTADA em parte (tema claro e Fase 1; abas novas nas fases seguintes) | Ver `ADR-036.md` |
| ADR-037 | Login social sobre o usuário interno: sem vínculo pelo e-mail, Minha conta, sessões e bloqueio | ADOTADA (pedido do responsável) | Ver `ADR-037.md`; substitui a decisão 3 do ADR-035 |
| ADR-038 | Produção no VPS da Hostinger com borda Caddy (HTTPS automático) | ADOTADA (pedido do responsável) | Ver `ADR-038.md` |
| ADR-039 | Convites, primeiro acesso por código de e-mail, aprovação por versão do acesso e Minha conta | ADOTADA (pedido do responsável); homologação PASS | Ver `ADR-039.md` |
| ADR-040 | APKs de release distribuídos pela página /aplicativos (só apps liberados; arquivos fora da imagem) | ADOTADA (pedido do responsável) | Ver `ADR-040.md` |
| ADR-041 | Primeiro uso real: convite sem SMTP com aprovação, login direto de funcionário e caminho do primeiro pedido | ADOTADA (pedido do responsável); produção 06/12 | Ver `ADR-041.md` |
| ADR-042 | Entrada salva no aparelho: offline_access nos apps e no site, rede ≠ saída, revogação imediata mantida | ADOTADA (pedido do responsável) | Ver `ADR-042.md` |
| ADR-043 | Assistente mais inteligente: 6 consultas novas, panorama, nome de produto/cliente, erro de digitação, períodos e conversa continuada | ADOTADA (pedido do responsável) | Ver `ADR-043.md` |
| ADR-044 | Criar login numa tela só: nome, usuário, função e senha do primeiro acesso; o sistema completa o cadastro | ADOTADA (pedido do responsável); produção 06/12 | Ver `ADR-044.md` |
