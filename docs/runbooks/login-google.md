# Runbook — Ligar "Entrar com Google" (ADR-037)

Quem faz: o responsável pela conta Google da empresa (passos 1–5) e o técnico do servidor (passos 6–9).
A conexão com a Hostinger **não** substitui nada disto: o Google só aceita o cliente OAuth criado no Google Cloud
pela conta do proprietário. Na Hostinger fica apenas o DNS do domínio de login (passo 0).

## Como funciona (para conferir cada passo)
- O Google conversa **só com o Keycloak** da empresa (provedor de identidade). Site e apps continuam abrindo a página
  do Keycloak no navegador do sistema (Authorization Code + PKCE); a senha do Google nunca passa pelo app.
- Por isso há **um único cliente OAuth do tipo "Aplicativo da Web" por ambiente**. Os APKs **não** precisam de cliente
  Android no Google nem de SHA-1/SHA-256: o retorno ao app é do Keycloak (`<applicationId>:/oauth2redirect`, ex.:
  `br.com.engenheiro.retirada:/oauth2redirect`), já cadastrado nos 5 clients do realm.
- A conta Google é guardada no Keycloak pelo **identificador estável do Google (`sub`)**, nunca pelo e-mail.

## 0. Pré-requisitos (fora do Google)
- Domínio público de login com HTTPS válido, ex.: `login.<domínio-da-empresa>` apontando para o servidor
  (registro A/AAAA no DNS da Hostinger, se o domínio estiver lá) e certificado ACME na borda (lacuna de produção
  D07/D09 — ver `docs/aceite/PENDENCIAS.md`).
- Keycloak de produção publicado nesse endereço (`--hostname=https://login.<domínio>`).

## 1. Projeto no Google Cloud
1. Entre em https://console.cloud.google.com com a conta Google **da empresa** (de preferência uma conta de
   administração, não pessoal) e crie o projeto **"Distribuidora Engenheiro – Login"**.
2. Ative o faturamento só se o Google exigir (login com OpenID Connect não tem custo).

## 2. Tela de consentimento (Google Auth Platform → Branding / Marca)
1. Menu ☰ → **Google Auth Platform** → **Primeiros passos**.
2. **Nome do app:** `Distribuidora de Cana Engenheiro`. **E-mail de suporte:** o e-mail de atendimento da empresa.
3. **Público (Audience): Externo** — funcionários usam contas Gmail pessoais. (Use "Interno" só se TODOS tiverem
   conta no Google Workspace da empresa.)
4. **Dados de contato do desenvolvedor:** e-mail técnico da empresa. Aceite a política de dados do Google.
5. Em **Branding**: página inicial `https://<domínio>`, política de privacidade `https://<domínio>/privacidade`
   (publicar antes), **Domínios autorizados**: `<domínio-da-empresa>`. Logo é opcional (com logo o Google pede
   verificação da marca, alguns dias).

## 3. Escopos (Data Access / Acesso a dados)
Adicione só: `openid`, `.../auth/userinfo.email`, `.../auth/userinfo.profile`. São escopos **não sensíveis**: não
exigem a verificação demorada do Google.

## 4. Publicação (Audience)
- Em **Testing**, só as contas listadas em "Usuários de teste" entram (bom para a homologação).
- Para produção: **Publicar app** → "Em produção". Sem isso, qualquer funcionário fora da lista vê "acesso bloqueado".
  Lembre: publicar NÃO dá acesso à empresa — no sistema, só entra quem o patrão liberou e vinculou a conta.

## 5. Clientes OAuth (Clients → Criar cliente)
Crie **um por ambiente**, tipo **Aplicativo da Web**:

| Ambiente | Nome | URI de redirecionamento autorizado |
|---|---|---|
| Produção | `Keycloak produção` | `https://login.<domínio>/realms/engenheiro/broker/google/endpoint` |
| Homologação (opcional) | `Keycloak homologação` | `https://login.homolog.localtest.me:8443/realms/engenheiro/broker/google/endpoint` |

- "Origens JavaScript autorizadas": deixe vazio (o navegador não chama o Google direto).
- A URI exata de cada ambiente é impressa pelo passo 7 — copie dela.
- **Não** crie clientes "Android" nem "iOS" (não são usados — ver "Como funciona").
- Copie o **ID do cliente** e a **Chave secreta**. A chave aparece completa só na criação: guarde-a no cofre da
  empresa. Nunca cole em chat, e-mail, código, APK ou no repositório.

## 6. Segredo no servidor
No servidor que roda o Keycloak (não no computador de quem desenvolve, para produção):
```bash
install -m 600 /dev/null ~/.config/engenheiro/google-oidc.env
```
Edite o arquivo com `GOOGLE_CLIENT_ID=...` e `GOOGLE_CLIENT_SECRET=...` (modelo: `infra/keycloak/google-oidc.env.example`).

## 7. Aplicar no Keycloak
```bash
infra/keycloak/configurar-login.sh producao      # ou homologacao / local
```
O script é idempotente: tema pt-BR, fluxo **google-sem-vinculo** (conta Google sem vínculo é recusada com
"Convite necessário"; nada é criado nem ligado pelo e-mail), 2ª etapa depois do Google, claim `idp` (forma de entrada
no histórico), papel `manage-account-links` (cada pessoa vincula só a própria conta), eventos de login por 90 dias,
`registrationAllowed=false` e o IdP `google` com PKCE. Ao final imprime a URI do passo 5.
Para produção, confira no início do script o nome do container e as variáveis do `.env` de produção (o compose de
produção ainda não existe — lacuna registrada na F16).

## 8. Conferir
1. Abra o site: aparece **Entrar com Google** acima de **Entrar com usuário e senha** (a API consulta o Keycloak).
2. Com uma conta Google **não vinculada**: a tela diz "Convite necessário" — nenhum usuário é criado.
3. Entre com usuário e senha → **Minha conta** (clique no seu nome no topo do site, ou no círculo com as iniciais
   no app) → **Vincular conta Google** → Continuar → escolha a conta Google. Volta com "Conta Google vinculada".
4. Saia e use **Entrar com Google**: o patrão ainda digita o código do autenticador (2ª etapa).
5. Histórico (site → Equipe → Histórico): "Entrou" com `GOOGLE`/`PASSWORD` e "Vinculou conta Google".

## 9. Recuperação e desligamento
- **Perdeu acesso ao Google:** entra com usuário e senha (nunca é removida pelo Google; desvincular é recusado se a
  pessoa ficaria sem senha). Sem senha/código do patrão: o administrador do Keycloak (realm `master`, fora da borda
  pública) redefine a senha e o autenticador pelo console ou `kcadm.sh set-password`, como já previsto no runbook de
  implantação.
- **Bloqueio:** bloquear a pessoa no site (Equipe) desliga a conta no Keycloak (senha e Google), encerra as sessões e
  recusa na hora os tokens já emitidos.
- **Desligar o Google de vez:** remova o arquivo do passo 6 e, no Keycloak, apague o provedor `google`
  (`kcadm.sh delete identity-provider/instances/google -r engenheiro`); o botão some sozinho em até 60 s. Revogue o
  cliente no Google Cloud se a chave vazou.
