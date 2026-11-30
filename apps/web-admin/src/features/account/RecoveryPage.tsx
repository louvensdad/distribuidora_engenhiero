import marca from "../../assets/marca.svg";

/** Recuperação de acesso (ADR-039): usa o "Esqueci a senha" do provedor; sem e-mail configurado, um patrão ajuda. */
export function RecoveryPage() {
  return (
    <main className="entry">
      <section className="entry-card" aria-labelledby="rec-titulo">
        <img className="entry-brand" src={marca} alt="" />
        <h1 id="rec-titulo">Recuperar o acesso</h1>
        <ol>
          <li><strong>Esqueceu a senha?</strong> Na tela de login, toque em “Esqueci a senha” e siga o link enviado ao seu e-mail.</li>
          <li><strong>Perdeu o celular com o código de verificação (patrão)?</strong> Peça a outro patrão para conferir sua identidade e reconfigurar o acesso.</li>
          <li><strong>Entrava com Google e perdeu essa conta?</strong> Entre com e-mail e senha; se não tiver senha, use “Esqueci a senha”.</li>
          <li><strong>Conta bloqueada?</strong> Só um patrão pode desbloquear.</li>
        </ol>
        <p className="muted small">Ninguém da empresa pede sua senha. Se receber um pedido assim, avise o patrão.</p>
        <a className="btn btn-primary" href="/oauth2/authorization/engenheiro">Ir para o login</a>
      </section>
    </main>
  );
}
