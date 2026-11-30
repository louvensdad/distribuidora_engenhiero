# Instalar e atualizar os apps (produção)

Os quatro apps falam só com a produção: site/API `https://canaengenheiro.digital` e login
`https://login.canaengenheiro.digital`. São instalados direto no celular Android (sem Play Store — ADR-032).

| Arquivo | App | Para quem |
|---|---|---|
| `br.com.engenheiro.gestao-<versão>-producao.apk` | Engenheiro Patrão | dono |
| `br.com.engenheiro.retirada-<versão>-producao.apk` | Engenheiro Retirada | balcão e recebimento |
| `br.com.engenheiro.entregas-<versão>-producao.apk` | Engenheiro Entregas | coordenação e motoristas |
| `br.com.engenheiro.contabil-<versão>-producao.apk` | Engenheiro Contábil | contador |

Cada pessoa instala **só o app da própria função** — um app sem a função liberada mostra "esta conta não tem acesso".

## Antes de entregar o arquivo (quem administra)
1. Confira o SHA-256 do APK com o `SHA256SUMS` da mesma pasta:
   `sha256sum -c SHA256SUMS` → todos "OK". Arquivo diferente = não instale.
2. Entregue por cabo USB, pasta compartilhada da empresa ou link interno. Não use grupos abertos de mensagem.

## Instalar (primeira vez, no celular)
1. Abra o arquivo `.apk` baixado (Arquivos → Downloads).
2. O Android pede para permitir "instalar apps desta fonte": permita **só para o app usado para abrir o arquivo**
   (Arquivos ou Chrome) e volte.
3. Toque **Instalar**. Se o Play Protect avisar "app desconhecido", toque em **Mais detalhes → Instalar assim mesmo**
   (o app é da empresa e não está na loja).
4. Abra o app → **Entrar com usuário e senha** (ou **Entrar com Google**, quando a empresa ligar o Google e a pessoa
   já tiver vinculado a conta em Minha conta). O login abre no navegador do celular; a senha nunca é digitada dentro
   do app.
5. No primeiro acesso, a pessoa troca a senha temporária entregue pelo patrão (e o dono cadastra o autenticador).

## Atualizar para uma versão nova
1. Instale o APK novo **por cima** do antigo (mesmo passo a passo). A sessão e o que a pessoa pode ver continuam.
2. **Não desinstale antes**: perde a sessão e, se o aparelho não tiver rede, o trabalho pendente.
3. A versão aparece em Minha conta; o número de build sempre sobe (o Android recusa versão mais antiga).
4. Se o Android disser "pacote em conflito" / "app não instalado": o aparelho tem uma versão de teste (homologação
   ou depuração). Essa sim precisa ser desinstalada antes — avise quem administra.

## Se perder o celular
O patrão bloqueia a pessoa no site (Equipe) ou a pessoa encerra a sessão daquele aparelho em **Minha conta →
Sessões e dispositivos** a partir de outro aparelho. O bloqueio vale na hora para senha e Google.

## Chave de assinatura (quem administra)
Os APKs são assinados com `~/.config/engenheiro/producao/android/producao.jks` (senha em
`~/.config/engenheiro/producao/.env`). **Sem essa chave, os apps instalados nunca mais podem ser atualizados** — ela
precisa estar no cofre junto com a chave de backup (`docs/runbooks/implantacao-e-rollback.md`).
Gerar nova versão: `ENGENHEIRO_API=https://canaengenheiro.digital
ENGENHEIRO_ISSUER=https://login.canaengenheiro.digital/realms/engenheiro infra/operacao/construir_apps.sh producao`.
