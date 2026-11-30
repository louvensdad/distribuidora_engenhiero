import { Link } from "react-router";
import { Icon } from "../../components/Icon";
import { useSession } from "../../session/SessionContext";

interface Entry {
  icon: string;
  title: string;
  text: string;
  /** Destino já existente no site; sem destino = ainda sem contrato (NÃO CONFIGURADO). */
  to?: string;
  /** Basta uma destas capacidades para o item aparecer. */
  anyOf: string[];
}

/**
 * Configurações (redesign v2, desenho web-configuracoes; ADR-036 item 5): índice dos ajustes que já existem em outras
 * telas, cada um com a própria permissão (o servidor confere de novo ao abrir). Preferências e Notificações não têm
 * contrato nem provedor: aparecem como NÃO CONFIGURADO, sem simular nada.
 */
const ENTRIES: Entry[] = [
  { icon: "home", title: "Empresa e unidades", text: "Filiais, fuso e situação de cada unidade.", to: "/team/branches", anyOf: ["admin"] },
  { icon: "refresh", title: "Integrações", text: "Provedor fiscal, Pix e o que está NÃO CONFIGURADO.", to: "/finance/integrations",
    anyOf: ["invoices.view", "payments.confirm", "admin"] },
  { icon: "wallet", title: "Open Finance", text: "Conexões bancárias e lançamentos importados.", to: "/finance/open-finance",
    anyOf: ["company_cash.view"] },
  { icon: "ai", title: "IA da gestão", text: "Provedor, chave protegida e limite de uso (só o dono configura).", to: "/intelligence",
    anyOf: ["ai.view"] },
  { icon: "shield", title: "Segurança e acessos", text: "Quem pode o quê, campos sensíveis e bloqueio de contas.", to: "/team/access",
    anyOf: ["permissions.view"] },
  { icon: "settings", title: "Preferências", text: "NÃO CONFIGURADO: ainda não há preferências gravadas pelo sistema.",
    anyOf: ["admin", "invoices.view", "payments.confirm", "company_cash.view", "ai.view", "permissions.view"] },
  { icon: "bell", title: "Notificações", text: "NÃO CONFIGURADO: sem provedor de envio; os avisos aparecem na Central e nas Aprovações.",
    anyOf: ["admin", "invoices.view", "payments.confirm", "company_cash.view", "ai.view", "permissions.view"] },
];

export function SettingsPage() {
  const { can } = useSession();
  const shown = ENTRIES.filter((e) => e.anyOf.some(can));
  return (
    <section className="page" aria-labelledby="titulo-config">
      <header className="page-head">
        <div>
          <h1 id="titulo-config">Configurações</h1>
          <p className="muted">Os ajustes que já existem no sistema, em um só lugar. Cada um abre a tela de origem.</p>
        </div>
      </header>
      <ul className="settings-list">
        {shown.map((e) => (
          <li key={e.title}>
            {e.to ? (
              <Link className="card settings-item" to={e.to}>
                <Icon name={e.icon} size={22} />
                <span><strong>{e.title}</strong><span className="muted small">{e.text}</span></span>
                <Icon name="arrow" size={18} />
              </Link>
            ) : (
              <div className="card settings-item settings-off" aria-disabled="true">
                <Icon name={e.icon} size={22} />
                <span><strong>{e.title}</strong><span className="muted small">{e.text}</span></span>
              </div>
            )}
          </li>
        ))}
      </ul>
    </section>
  );
}
