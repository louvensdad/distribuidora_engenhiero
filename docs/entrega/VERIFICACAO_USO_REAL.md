# Verificação para uso real — commit a6ab581 (30/11/2026)

Produção: https://canaengenheiro.digital e https://login.canaengenheiro.digital (VPS Hostinger, ADR-038).
Regra desta verificação: teste automatizado **não** conta como conferência das telas após o login; cada item diz onde
e como foi visto.

## 1. Primeiro acesso do patrão — PENDENTE (depende do dono)
- Verificado: a conta `patrao` existe em produção, ativa, com **cadastro do autenticador e troca de senha
  obrigatórios** (`requiredActions = CONFIGURE_TOTP, UPDATE_PASSWORD`); a senha inicial leva à tela do autenticador
  (conferido por HTTPS, parando ali). A empresa, a Matriz e o patrão administrador foram criados pelo bootstrap.
- Pendente: o dono faz o primeiro acesso no próprio celular (autenticador + senha nova). Senha inicial só na máquina
  de operação: `~/.config/engenheiro/producao/senha-inicial-patrao` → apagar depois do primeiro acesso.

## 2. Telas e fluxos após o login
| Onde | Como | Resultado |
|---|---|---|
| Site, código a6ab581 (pilha local, dados fictícios) | Navegador real: senha + código, 16 itens da barra lateral e 20 subabas (36 telas) lidas uma a uma; detalhe de pedido; **cadastro de cliente pela tela**; registro no Histórico com o autor | 36/36 abertas com conteúdo; único aviso = "Open Finance NÃO CONFIGURADO" (correto). Cliente gravado e listado; Histórico: "Patrão Fictício · Cadastrou cliente · Site do patrão" |
| 4 apps, código a6ab581 (build de depuração, pilha local) | Emulador Android: login de cada função pelo navegador do sistema (patrão com código), toque em **todas as abas** (19), leitura da tela e captura; abertura de Documentos no Contábil | 19/19 abas com conteúdo, sem erro. Capturas `docs/evidence/telas-mobile/VERIF-a6ab581-*.png` |
| **Produção**, após o login | — | **PENDENTE**: só existe a conta do dono e ela aguarda o primeiro acesso. Depois dele, repetir o roteiro acima em produção (lista na seção 6) |

## 3. APKs de release de produção — ENTREGUES
`~/.local/state/engenheiro/artefatos/apps-producao-a6ab58167251/` (+ `SHA256SUMS`, `manifesto.json`):

| App | Arquivo | SHA-256 |
|---|---|---|
| Patrão | `br.com.engenheiro.gestao-0.1.0+81-producao.apk` | `44ec627f3867f754734718baf873e1cb5ada4309eef9b535caadfa8e26ea7b29` |
| Retirada | `br.com.engenheiro.retirada-0.1.0+81-producao.apk` | `3ceb178d608f0cecb26b400cc373f72577d4dba7d00e7c55bbbf532a3cb37608` |
| Entregas | `br.com.engenheiro.entregas-0.1.0+81-producao.apk` | `cfa75dcdde7acf61431c5ccbb7ce43a738fd19eb511bb5bba2b332a40eb810a3` |
| Contábil | `br.com.engenheiro.contabil-0.1.0+81-producao.apk` | `0cd9b24f2d4fa259fd99e4574c4366bbfa6d7b0a91908a97eb27f8f0a1f04630` |

- Verificado no build: assinatura com a chave de produção (certificado `c8bea906…`), não depuráveis, rede só HTTPS,
  **sem** CA de teste, versão 0.1.0 build 81.
- Verificado no emulador: os 4 instalam (`sha256sum -c` OK), abrem a tela de entrada e levam ao login **da produção**
  no navegador do sistema, com certificado público válido. Mostram só "usuário e senha" porque o Google está NÃO
  CONFIGURADO (correto).
- **Achado e corrigido:** a tela de login da produção estava no visual padrão do Keycloak (o deploy recriava a pasta do
  tema e o Keycloak ficava preso à pasta antiga). Corrigido o `infra/producao/implantar.sh` (atualiza no lugar) e
  recriado só o Keycloak; conferido de novo nos apps: tela da Distribuidora.
- Pendente: login real e telas após o login **com os APKs de produção** (depende do item 1 e das contas dos
  funcionários). Instalação/atualização: `docs/entrega/INSTALAR_APPS_PRODUCAO.md`.

## 4. Login com Google — PENDENTE (depende da conta Google do proprietário)
- Verificado antes (ADR-037, commit 3093a06): Google só entra em conta já vinculada em Minha conta, convite/bloqueio/
  permissões mantidos — e2e 32/32 local, 11/11 na homologação, navegador, emulador e APK assinado (Google de teste).
- Em produção hoje: "Entrar com Google" NÃO CONFIGURADO (site e apps escondem o botão).
- Pendente: o proprietário cria o cliente OAuth "Aplicativo da Web" no Google Cloud com a URI
  `https://login.canaengenheiro.digital/realms/engenheiro/broker/google/endpoint` (`docs/runbooks/login-google.md`);
  depois, no servidor: `/opt/engenheiro/google-oidc.env` (600) e `./configurar-login.sh producao`. Os APKs não
  precisam ser refeitos.

## 5. Backup — chave fora desta máquina PENDENTE; restauração VERIFICADA
- Verificado: backup diário cifrado no VPS (06:30 UTC), cópia diária para esta máquina, e **ensaio de restauração em
  ambiente isolado** (Postgres descartável sem rede) com o backup feito antes da última implantação: integridade,
  decifragem, dois bancos restaurados, schema 19 e contagens iguais ao manifesto, conta do dono presente — PASS em 8 s.
- Pendente: cópia protegida **fora desta máquina** de `~/.config/engenheiro/producao/backup-gpg`,
  `~/.config/engenheiro/producao/servidor.env` **e da chave de assinatura dos apps**
  `~/.config/engenheiro/producao/android/` + `~/.config/engenheiro/producao/.env` (sem ela os apps não podem ser
  atualizados). O arquivo cifrado criado antes foi apagado antes de ir para a nuvem — refazer e conferir.

## 6. Roteiro após o primeiro acesso do dono (produção)
1. Site: barra lateral (16 itens), Configurações, Minha conta (sessões), Equipe → criar 1 funcionário de teste real.
2. App Patrão (APK de produção): login com o código, abas Início/Central/Relatórios/IA/Mais.
3. Funcionário de teste: login no app da função com a senha temporária, troca de senha, uma operação simples;
   bloquear no site e conferir que o app sai.
4. Histórico mostra cada ação com o usuário real e a forma de entrada.
