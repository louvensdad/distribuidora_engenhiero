package br.com.engenheiro.api.ai;

import br.com.engenheiro.api.central.ApprovalCenterService;
import br.com.engenheiro.api.finance.Journal;
import br.com.engenheiro.api.identityaccess.domain.Actor;
import br.com.engenheiro.api.shared.web.ApiException;
import java.math.BigDecimal;
import java.text.Normalizer;
import java.time.Clock;
import java.time.LocalDate;
import java.time.format.DateTimeFormatter;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.springframework.stereotype.Component;
import tools.jackson.core.type.TypeReference;
import tools.jackson.databind.json.JsonMapper;

/**
 * Assistente interno (ADR-034): responde sem provedor de IA externo. Entende o ASSUNTO e o PERÍODO da pergunta por
 * palavras-chave, consulta as mesmas ferramentas somente leitura da IA (com a permissão de quem pergunta) e a central
 * de aprovações, e explica "como faço" com os passos das telas reais. Não inventa nem estima: só repete números
 * calculados pelo sistema; o que não entende, diz que não entendeu e mostra o que sabe responder. Custo zero.
 */
@Component
public class InternalAssistant {
    public static final String PROVIDER = "interno";
    public static final String MODEL = "assistente-interno-v1";

    public record Reply(String answer, List<AiService.ToolUse> tools, List<AiTools.Source> sources, List<String> limitations) {
    }

    private static final DateTimeFormatter BR = DateTimeFormatter.ofPattern("dd/MM/yyyy");
    private static final Pattern PLATE = Pattern.compile("\\b([a-z]{3})[- ]?([0-9][a-z0-9][0-9]{2})\\b");
    private static final String[] MONTHS = {"janeiro", "fevereiro", "marco", "abril", "maio", "junho", "julho", "agosto",
            "setembro", "outubro", "novembro", "dezembro"};

    private final AiTools tools;
    private final ApprovalCenterService approvals;
    private final JsonMapper json;
    private final Clock clock;

    public InternalAssistant(AiTools tools, ApprovalCenterService approvals, JsonMapper json, Clock clock) {
        this.tools = tools;
        this.approvals = approvals;
        this.json = json;
        this.clock = clock;
    }

    // ---------------- entendimento ----------------

    static String norm(String s) {
        String n = Normalizer.normalize(s.toLowerCase(Locale.ROOT), Normalizer.Form.NFD).replaceAll("\\p{M}", "");
        return " " + n.replaceAll("[^a-z0-9]+", " ").trim() + " ";
    }

    private static boolean any(String q, String... words) {
        for (String w : words) {
            if (q.contains(" " + w)) { // começo de palavra: "despesa" casa "despesas"
                return true;
            }
        }
        return false;
    }

    /** Período citado na pergunta; sem citação, o período escolhido na tela. */
    AiTools.Period period(String q, AiTools.Period screen) {
        LocalDate today = LocalDate.ofInstant(clock.instant(), Journal.COMMERCIAL);
        if (any(q, "hoje")) {
            return new AiTools.Period(today, today.plusDays(1));
        }
        if (any(q, "ontem")) {
            return new AiTools.Period(today.minusDays(1), today);
        }
        if (any(q, "semana", "7 dias", "sete dias")) {
            return new AiTools.Period(today.minusDays(6), today.plusDays(1));
        }
        if (q.contains(" mes passado ") || q.contains(" mes anterior ") || q.contains(" ultimo mes ")) {
            LocalDate f = today.withDayOfMonth(1).minusMonths(1);
            return new AiTools.Period(f, f.plusMonths(1));
        }
        if (q.contains(" este ano ") || q.contains(" neste ano ") || q.contains(" no ano ") || q.contains(" do ano ")) {
            return new AiTools.Period(today.withDayOfYear(1), today.plusDays(1));
        }
        for (int i = 0; i < MONTHS.length; i++) {
            Matcher m = Pattern.compile(" " + MONTHS[i] + "(?: de)?(?: (20[0-9]{2}))? ").matcher(q);
            if (m.find()) {
                int year = m.group(1) != null ? Integer.parseInt(m.group(1))
                        : (i + 1 > today.getMonthValue() ? today.getYear() - 1 : today.getYear());
                LocalDate f = LocalDate.of(year, i + 1, 1);
                return new AiTools.Period(f, f.plusMonths(1));
            }
        }
        if (q.contains(" este mes ") || q.contains(" neste mes ") || q.contains(" mes atual ")) {
            LocalDate f = today.withDayOfMonth(1);
            return new AiTools.Period(f, f.plusMonths(1));
        }
        return screen;
    }

    enum Topic { RESUMO, DESPESAS, VEICULO, CONTADOR, ESTOQUE, COMPARAR, META, APROVACOES }

    Set<Topic> topics(String q) {
        Set<Topic> t = new LinkedHashSet<>();
        if (any(q, "compar", "versus", " vs ", "em relacao", "melhor que", "pior que", "cresceu", "caiu", "diferenca")) {
            t.add(Topic.COMPARAR);
        }
        if (any(q, "lucro", "resultado", "receita", "venda", "vendi", "vendeu", "vendemos", "faturamento", "faturou",
                "faturei", "margem", "cmv", "prejuizo", "ganh", "caixa", "dinheiro", "saldo do banco")) {
            t.add(Topic.RESUMO);
        }
        if (any(q, "despesa", "gasto", "gastei", "gastou", "gastamos", "categoria", "custo fixo", "conta de")) {
            t.add(Topic.DESPESAS);
        }
        if (PLATE.matcher(q).find() || any(q, "veiculo", "caminhao", "carro", "frota", "combustivel", "abastec",
                "diesel", "placa", "revisao", "licenciamento")) {
            t.add(Topic.VEICULO);
        }
        if (any(q, "contador", "contabil", "guia", "imposto", "das ", "folha", "documento", "fiscal")) {
            t.add(Topic.CONTADOR);
        }
        if (any(q, "estoque", "perda", "quebra", "estragou", "sobrou", "saldo de", "quanto tem", "quanta", "duzia",
                "feixe")) {
            t.add(Topic.ESTOQUE);
        }
        if (any(q, "meta", "objetivo", "alvo")) {
            t.add(Topic.META);
        }
        if (any(q, "aprova", "aprovac", "pendente", "pendencia", "esperando", "autoriz", "decidir", "conferir")) {
            t.add(Topic.APROVACOES);
        }
        if (t.contains(Topic.VEICULO) && t.contains(Topic.DESPESAS)) {
            t.remove(Topic.DESPESAS); // "gasto do caminhão" é do veículo
        }
        if (t.contains(Topic.COMPARAR)) {
            t.remove(Topic.RESUMO);
        }
        if (t.contains(Topic.CONTADOR) && !any(q, "aprova", "aprovac", "autoriz")) {
            t.remove(Topic.APROVACOES); // "pendente com o contador" é do contador
        }
        return t;
    }

    static boolean isHowTo(String q) {
        return any(q, "como ", "onde ", "o que faco", "o que eu faco", "ajuda", "passo", "ensina", "tutorial",
                "nao sei", "consigo", "posso ", "da pra", "e possivel");
    }

    // ---------------- resposta ----------------

    public Reply answer(Actor actor, String question, AiTools.Period screen) {
        String q = norm(question);
        Set<Topic> topics = topics(q);
        List<AiService.ToolUse> used = new ArrayList<>();
        Set<AiTools.Source> sources = new LinkedHashSet<>();
        Set<String> limitations = new LinkedHashSet<>();
        StringBuilder out = new StringBuilder();

        String help = isHowTo(q) ? Help.find(q) : null;
        if (help != null) {
            out.append(help);
        }
        if (help == null || topics.contains(Topic.APROVACOES) && !any(q, "como ")) {
            AiTools.Period p = period(q, screen);
            for (Topic t : topics) {
                if (used.size() >= 3) {
                    limitations.add("Respondi só os 3 primeiros assuntos; pergunte o resto em seguida.");
                    break;
                }
                String part = switch (t) {
                    case RESUMO -> resumo(actor, p, used, sources, limitations);
                    case DESPESAS -> despesas(actor, p, used, sources, limitations);
                    case VEICULO -> veiculo(actor, q, p, used, sources, limitations);
                    case CONTADOR -> contador(actor, p, used, sources, limitations);
                    case ESTOQUE -> estoque(actor, p, used, sources, limitations);
                    case COMPARAR -> comparar(actor, p, used, sources, limitations);
                    case META -> metas(actor, p, used, sources, limitations);
                    case APROVACOES -> aprovacoes(actor, used, sources, limitations);
                };
                if (part != null && !part.isBlank()) {
                    if (!out.isEmpty()) {
                        out.append("\n\n");
                    }
                    out.append(part);
                }
            }
        }
        if (out.isEmpty()) {
            out.append(isHowTo(q) ? Help.MENU : NAO_ENTENDI);
            limitations.add("O assistente interno entende assuntos e períodos por palavras-chave; com uma chave de IA "
                    + "configurada, perguntas livres são respondidas pela IA.");
        }
        return new Reply(out.toString(), used, new ArrayList<>(sources), new ArrayList<>(limitations));
    }

    static final String NAO_ENTENDI = """
            Não entendi o assunto. Eu respondo, com os números do sistema e a sua permissão:
            • resultado: "qual o lucro deste mês?", "quanto vendemos ontem?"
            • despesas: "gastos por categoria em outubro"
            • veículo: "gastos do caminhão ABC1D23"
            • estoque e perdas: "quanto tem em estoque?", "perdas da semana"
            • contador: "o que está pendente com o contador?"
            • comparação: "compare com o mês passado"
            • metas: "como está a meta do mês?"
            • aprovações: "o que está esperando aprovação?"
            • como fazer: "como faço um pedido?", "como dou desconto?", "como fecho o caixa?\"""";

    private Map<String, Object> run(Actor actor, String tool, Map<String, Object> input, AiTools.Period p,
                                    List<AiService.ToolUse> used, Set<AiTools.Source> sources, Set<String> lim) {
        AiTools.Outcome o = tools.run(actor, tool, input, p);
        Map<String, Object> data = parse(o.content());
        used.add(new AiService.ToolUse(tool, AiTools.label(tool), input, !o.error(),
                o.error() ? String.valueOf(data.get("erro")) : null));
        sources.addAll(o.sources());
        lim.addAll(o.limitations());
        return o.error() ? null : data;
    }

    private Map<String, Object> parse(String s) {
        try {
            return json.readValue(s, new TypeReference<Map<String, Object>>() {
            });
        } catch (RuntimeException e) {
            return Map.of();
        }
    }

    private static String periodo(AiTools.Period p) {
        LocalDate last = p.to().minusDays(1);
        return p.from().equals(last) ? "em " + BR.format(p.from())
                : "de " + BR.format(p.from()) + " a " + BR.format(last);
    }

    private static Map<String, Object> range(AiTools.Period p) {
        return Map.of("inicio", p.from().toString(), "fim", p.to().minusDays(1).toString());
    }

    static String brl(Object v) {
        if (v == null) {
            return "(oculto pela sua permissão)";
        }
        BigDecimal b = new BigDecimal(v.toString()).setScale(2, java.math.RoundingMode.HALF_UP);
        String s = String.format(Locale.forLanguageTag("pt-BR"), "%,.2f", b.abs());
        return (b.signum() < 0 ? "-R$ " : "R$ ") + s;
    }

    private static String num(Object v) {
        if (v == null) {
            return "—";
        }
        BigDecimal b = new BigDecimal(v.toString()).stripTrailingZeros();
        return b.scale() <= 0 ? b.toPlainString() : b.toPlainString().replace('.', ',');
    }

    private static final Map<String, String[]> UNITS = Map.of("UNIDADE", new String[]{"unidade", "unidades"},
            "DUZIA", new String[]{"dúzia", "dúzias"}, "FEIXE", new String[]{"feixe", "feixes"},
            "MACO", new String[]{"maço", "maços"}, "CAIXA", new String[]{"caixa", "caixas"},
            "SACO", new String[]{"saco", "sacos"}, "KG", new String[]{"kg", "kg"},
            "TONELADA", new String[]{"tonelada", "toneladas"});

    /** Mesmos rótulos das telas (singular só para exatamente 1). */
    static String unit(Object code, Object qty) {
        String c = String.valueOf(code);
        String[] u = UNITS.getOrDefault(c, new String[]{c.toLowerCase(Locale.ROOT), c.toLowerCase(Locale.ROOT)});
        try {
            return qty != null && new BigDecimal(qty.toString()).abs().compareTo(BigDecimal.ONE) == 0 ? u[0] : u[1];
        } catch (NumberFormatException e) {
            return u[1];
        }
    }

    @SuppressWarnings("unchecked")
    private static Map<String, Object> map(Object o) {
        return o instanceof Map<?, ?> m ? (Map<String, Object>) m : Map.of();
    }

    @SuppressWarnings("unchecked")
    private static List<Object> list(Object o) {
        return o instanceof List<?> l ? (List<Object>) l : List.of();
    }

    private String resumo(Actor a, AiTools.Period p, List<AiService.ToolUse> u, Set<AiTools.Source> s, Set<String> l) {
        Map<String, Object> d = run(a, "consultar_resumo", range(p), p, u, s, l);
        if (d == null) {
            return "Você não tem permissão para ver o resultado da empresa.";
        }
        Map<String, Object> r = map(d.get("resultado"));
        Map<String, Object> sold = map(d.get("vendido"));
        StringBuilder b = new StringBuilder("Resultado " + periodo(p) + " (" + d.get("unidade") + "):");
        b.append("\n• Vendas (receita líquida): ").append(brl(r.get("net_revenue")));
        b.append("\n• CMV (custo do que foi vendido): ").append(brl(r.get("cogs")));
        b.append("\n• Despesas: ").append(brl(r.get("expenses_total")));
        b.append("\n• Perdas: ").append(brl(r.get("losses")));
        b.append("\n• Lucro: ").append(brl(r.get("profit")));
        if (r.get("margin_percent") != null) {
            b.append(" (margem ").append(num(r.get("margin_percent"))).append("%)");
        }
        if (!sold.isEmpty()) {
            b.append("\n• Pedidos concluídos: ").append(sold.get("orders"));
            if (sold.get("quantity_total") != null) {
                b.append(" · ").append(num(sold.get("quantity_total"))).append(" ")
                        .append(unit(sold.get("unit"), sold.get("quantity_total")));
            }
        }
        Map<String, Object> cash = map(d.get("caixa"));
        if (cash.get("available") != null) {
            b.append("\n• Caixa disponível agora: ").append(brl(cash.get("available")));
        }
        if (Boolean.TRUE.equals(d.get("fechado"))) {
            b.append("\nO mês está fechado: estes são os números do fechamento.");
        }
        return b.toString();
    }

    private String despesas(Actor a, AiTools.Period p, List<AiService.ToolUse> u, Set<AiTools.Source> s, Set<String> l) {
        Map<String, Object> d = run(a, "listar_despesas_por_categoria", range(p), p, u, s, l);
        if (d == null) {
            return "Você não tem permissão para ver as despesas.";
        }
        List<Object> cats = list(d.get("categorias")).stream()
                .filter(c -> map(c).get("amount") != null && new BigDecimal(map(c).get("amount").toString()).signum() != 0)
                .toList();
        if (cats.isEmpty()) {
            return "Nenhuma despesa lançada " + periodo(p) + ".";
        }
        StringBuilder b = new StringBuilder("Despesas " + periodo(p) + ": total " + brl(d.get("total")));
        for (Object c : cats) {
            Map<String, Object> m = map(c);
            b.append("\n• ").append(m.get("label")).append(": ").append(brl(m.get("amount")));
        }
        return b.toString();
    }

    private String veiculo(Actor a, String q, AiTools.Period p, List<AiService.ToolUse> u, Set<AiTools.Source> s,
                           Set<String> l) {
        Matcher m = PLATE.matcher(q);
        if (!m.find()) {
            return "Diga a placa do veículo (ex.: \"gastos do caminhão ABC1D23 este mês\"). A lista está em Operação → Frota.";
        }
        String plate = (m.group(1) + m.group(2)).toUpperCase(Locale.ROOT);
        Map<String, Object> in = new LinkedHashMap<>(range(p));
        in.put("placa", plate);
        Map<String, Object> d = run(a, "detalhar_veiculo", in, p, u, s, l);
        if (d == null) {
            return "Não achei o veículo " + plate + " entre os que você pode ver.";
        }
        Map<String, Object> v = map(d.get("veiculo"));
        StringBuilder b = new StringBuilder("Veículo " + v.get("placa"));
        if (v.get("modelo") != null && !v.get("modelo").toString().isEmpty()) {
            b.append(" (").append(v.get("modelo")).append(")");
        }
        b.append(":");
        if (!"".equals(v.get("hodometro_km"))) {
            b.append("\n• Hodômetro: ").append(num(v.get("hodometro_km"))).append(" km");
        }
        if (!"".equals(v.get("proxima_revisao_km"))) {
            b.append("\n• Próxima revisão: ").append(num(v.get("proxima_revisao_km"))).append(" km");
        }
        if (!"".equals(v.get("licenciamento_ate"))) {
            b.append("\n• Licenciamento até ").append(v.get("licenciamento_ate"));
        }
        if (d.containsKey("total_combustivel")) {
            b.append("\n• Combustível ").append(periodo(p)).append(": ").append(brl(d.get("total_combustivel")));
            b.append("\n• Outros gastos: ").append(brl(d.get("total_outros_gastos")));
        }
        return b.toString();
    }

    private String contador(Actor a, AiTools.Period p, List<AiService.ToolUse> u, Set<AiTools.Source> s, Set<String> l) {
        Map<String, Object> d = run(a, "consultar_pendencias_contador", Map.of(), p, u, s, l);
        if (d == null) {
            return "Você não tem permissão para ver guias, folha e documentos.";
        }
        List<Object> guias = list(d.get("guias"));
        List<Object> folhas = list(d.get("folhas"));
        List<Object> docs = list(d.get("solicitacoes_de_documento"));
        if (guias.isEmpty() && folhas.isEmpty() && docs.isEmpty()) {
            return "Nada pendente com o contador agora.";
        }
        StringBuilder b = new StringBuilder("Com o contador:");
        for (Object o : guias.subList(0, Math.min(5, guias.size()))) {
            Map<String, Object> g = map(o);
            b.append("\n• Guia ").append(g.get("tipo")).append(" ").append(g.get("descricao")).append(" — ")
                    .append(brl(g.get("valor"))).append(", vence ").append(g.get("vencimento")).append(" (")
                    .append(estado(g.get("situacao"))).append(")");
        }
        for (Object o : folhas.subList(0, Math.min(3, folhas.size()))) {
            Map<String, Object> f = map(o);
            b.append("\n• Folha ").append(f.get("competencia")).append(" (").append(estado(f.get("situacao"))).append(")");
        }
        if (!docs.isEmpty()) {
            b.append("\n• ").append(docs.size()).append(" solicitação(ões) de documento em aberto");
        }
        return b.toString();
    }

    private static String estado(Object st) {
        return switch (String.valueOf(st)) {
            case "DRAFT" -> "em preparo";
            case "SUBMITTED" -> "esperando aprovação";
            case "RETURNED" -> "devolvida para correção";
            case "APPROVED" -> "aprovada, ainda não paga";
            case "PENDING" -> "pendente";
            default -> String.valueOf(st).toLowerCase(Locale.ROOT);
        };
    }

    private String estoque(Actor a, AiTools.Period p, List<AiService.ToolUse> u, Set<AiTools.Source> s, Set<String> l) {
        Map<String, Object> d = run(a, "consultar_estoque_perdas", range(p), p, u, s, l);
        if (d == null) {
            return "Você não tem permissão para ver o estoque.";
        }
        StringBuilder b = new StringBuilder();
        List<Object> saldo = list(d.get("saldo_por_unidade"));
        if (!saldo.isEmpty()) {
            b.append("Estoque agora:");
            for (Object o : saldo) {
                Map<String, Object> t = map(o);
                b.append("\n• ").append(num(t.get("available"))).append(" ").append(unit(t.get("base_unit"), t.get("available")))
                        .append(" disponíveis (")
                        .append(num(t.get("physical"))).append(" no físico, ").append(num(t.get("reserved")))
                        .append(" reservados para pedidos)");
            }
        }
        List<Object> perdas = list(d.get("perdas"));
        if (d.containsKey("perdas")) {
            if (!b.isEmpty()) {
                b.append("\n");
            }
            if (perdas.isEmpty()) {
                b.append("Nenhuma perda registrada ").append(periodo(p)).append(".");
            } else {
                b.append("Perdas ").append(periodo(p)).append(": ").append(perdas.size()).append(" registro(s)");
                for (Object o : perdas.subList(0, Math.min(5, perdas.size()))) {
                    Map<String, Object> x = map(o);
                    b.append("\n• ").append(x.get("produto")).append(": ").append(num(x.get("quantidade"))).append(" ")
                            .append(unit(x.get("unidade"), x.get("quantidade"))).append(" — ")
                            .append(x.get("motivo"));
                    if (x.get("custo") != null) {
                        b.append(" (").append(brl(x.get("custo"))).append(")");
                    }
                }
            }
        }
        return b.toString();
    }

    private String comparar(Actor a, AiTools.Period p, List<AiService.ToolUse> u, Set<AiTools.Source> s, Set<String> l) {
        long days = p.to().toEpochDay() - p.from().toEpochDay();
        boolean month = p.from().getDayOfMonth() == 1 && p.to().equals(p.from().plusMonths(1));
        AiTools.Period prev = month ? new AiTools.Period(p.from().minusMonths(1), p.from())
                : new AiTools.Period(p.from().minusDays(days), p.from());
        Map<String, Object> in = Map.of("a_inicio", prev.from().toString(), "a_fim", prev.to().minusDays(1).toString(),
                "b_inicio", p.from().toString(), "b_fim", p.to().minusDays(1).toString());
        Map<String, Object> d = run(a, "comparar_periodos", in, p, u, s, l);
        if (d == null) {
            return "Você não tem permissão para comparar resultados.";
        }
        StringBuilder b = new StringBuilder("Comparação: " + periodo(p) + " × " + periodo(prev) + " (anterior):");
        for (Object o : list(d.get("comparacao"))) {
            Map<String, Object> m = map(o);
            b.append("\n• ").append(m.get("medida")).append(": ").append(brl(m.get("periodo_b"))).append(" × ")
                    .append(brl(m.get("periodo_a")));
            if (m.get("diferenca_b_menos_a") != null) {
                BigDecimal diff = new BigDecimal(m.get("diferenca_b_menos_a").toString());
                b.append(" (").append(diff.signum() > 0 ? "+" : "").append(brl(diff)).append(")");
            }
        }
        return b.toString();
    }

    private String metas(Actor a, AiTools.Period p, List<AiService.ToolUse> u, Set<AiTools.Source> s, Set<String> l) {
        Map<String, Object> d = run(a, "consultar_meta", range(p), p, u, s, l);
        if (d == null) {
            return "Você não tem permissão para ver as metas.";
        }
        List<Object> metas = list(d.get("metas"));
        if (metas.isEmpty()) {
            return "Nenhuma meta cadastrada " + periodo(p) + ". Cadastre em Relatórios → Metas.";
        }
        StringBuilder b = new StringBuilder("Metas " + periodo(p) + ":");
        for (Object o : metas) {
            Map<String, Object> m = map(o);
            b.append("\n• ").append(m.get("titulo")).append(": alvo ")
                    .append("BRL".equals(m.get("unidade_de_medida")) ? brl(m.get("alvo")) : num(m.get("alvo")))
                    .append(" (").append(m.get("medida")).append(", ").append(m.get("unidade")).append(")");
        }
        b.append("\nO andamento de cada meta aparece em Relatórios → Metas.");
        return b.toString();
    }

    private String aprovacoes(Actor a, List<AiService.ToolUse> u, Set<AiTools.Source> s, Set<String> l) {
        ApprovalCenterService.Center c;
        try {
            c = approvals.center(a);
        } catch (ApiException e) {
            u.add(new AiService.ToolUse("central_de_aprovacoes", "aprovações", Map.of(), false, e.code().name()));
            return "Não consegui abrir a central de aprovações para você.";
        }
        u.add(new AiService.ToolUse("central_de_aprovacoes", "aprovações", Map.of(), true, null));
        s.add(new AiTools.Source("central_de_aprovacoes", "Aprovações", "/overview/approvals"));
        if (c.items().isEmpty()) {
            return "Nada esperando a sua decisão agora.";
        }
        StringBuilder b = new StringBuilder(c.items().size() + " item(ns) esperando a sua decisão:");
        for (var it : c.items().subList(0, Math.min(6, c.items().size()))) {
            b.append("\n• ").append(it.title());
            if (it.amount() != null) {
                b.append(" — ").append(brl(it.amount()));
            }
            if (it.requested_by() != null) {
                b.append(" (pedido por ").append(it.requested_by()).append(")");
            }
        }
        if (c.items().size() > 6) {
            b.append("\n… e mais ").append(c.items().size() - 6).append(".");
        }
        b.append("\nDecida em Visão geral → Aprovações (no app Patrão: Mais → Aprovações). Aprovar não paga.");
        return b.toString();
    }

    // ---------------- "como faço" ----------------

    /** Passo a passo com os rótulos reais das telas (site e apps). */
    static final class Help {
        private record Entry(String[] keys, String text) {
        }

        static final String MENU = """
                Posso explicar como fazer: pedido, desconto, pagamento/Pix, retirada ou entrega, caixa do turno,
                cancelamento e devolução, entrada de mercadoria, perda de estoque, viagem e motorista, gasto de veículo,
                despesa, guia e folha, nota fiscal, funcionário e acesso aos apps, senha, metas, relatórios e fechamento do
                mês, e a chave da IA. Pergunte, por exemplo: "como faço um pedido?\"""";

        private static final List<Entry> ENTRIES = List.of(
                new Entry(new String[]{"desconto"}, """
                        Desconto no pedido:
                        1. Abra o pedido ANTES de receber o pagamento (site: Vendas → Pedidos; app Retirada: Pedidos).
                        2. Toque em "Pedir desconto", informe o desconto final de cada item e o motivo.
                        3. Dentro da sua alçada vale na hora. Acima dela, fica "Aguardando aprovação" e aparece para
                           quem tem alçada em Visão geral → Aprovações (app Patrão: Mais → Aprovações)."""),
                new Entry(new String[]{"pix", "pagamento", "receber", "troco", "cartao", "dinheiro"}, """
                        Receber um pedido:
                        1. Abra o pedido e use "Registrar pagamento" (app: "Registrar recebimento").
                        2. Dinheiro: informe quanto o cliente entregou — o troco é calculado pelo sistema. Precisa do
                           caixa do turno aberto.
                        3. Pix/transferência: fica "aguardando conferência"; comprovante sozinho não confirma. Quem tem
                           permissão confere no pedido ou em Visão geral → Aprovações.
                        4. Pode dividir em mais de um meio; a soma tem de fechar o saldo."""),
                new Entry(new String[]{"pedido", "venda", "vender"}, """
                        Fazer um pedido:
                        1. Site: Vendas → Pedidos → "Novo pedido". App Retirada: Atendimento → escolha o cliente → novo
                           pedido. Entrega: app Entregas ou o tipo "Entrega" no site, com endereço e pagamento combinado.
                        2. Escolha cliente, produto e quantidade — o preço vem do sistema.
                        3. Salvar reserva o estoque; a venda só conta quando a mercadoria sai (retirada/entrega)."""),
                new Entry(new String[]{"retirada", "retirar", "entregar", "entrega parcial"}, """
                        Registrar a saída da mercadoria:
                        1. Abra o pedido pago e use "Registrar retirada" (ou "Registrar entrega de tudo" no site).
                        2. Parcial: "Retirada parcial" com a quantidade de cada item; o resto fica pendente.
                        Só sai o que está pago (Pix aguardando conferência não conta)."""),
                new Entry(new String[]{"caixa", "turno", "fechar o caixa", "abrir o caixa"}, """
                        Caixa do turno:
                        1. Abrir: app Retirada → Caixa → "Abrir caixa" com o troco inicial (site: Financeiro → Caixa do turno).
                        2. Fechar: conte o dinheiro e use "Fechar e enviar para conferência"; se não bater, escreva a
                           justificativa.
                        3. O dono confere em Visão geral → Aprovações."""),
                new Entry(new String[]{"cancel", "devolu", "estorn"}, """
                        Cancelar ou devolver:
                        • Pedido ainda não entregue: abra o pedido → "Cancelar pedido" com o motivo (libera o estoque).
                        • Já entregue: "Registrar devolução" com a quantidade e o motivo.
                        • Pagamento confirmado errado: no pedido, "Estornar" (precisa da permissão de estorno)."""),
                new Entry(new String[]{"recebimento", "entrada de mercadoria", "chegou", "fornecedor", "compra"}, """
                        Entrada de mercadoria:
                        1. Site: Operação → Recebimentos → novo recebimento (app Retirada para o recebedor).
                        2. Fornecedor, produto, quantidade recebida e custo; anexe a nota se tiver.
                        3. Confirmar soma ao estoque e cria a conta a pagar."""),
                new Entry(new String[]{"perda", "quebra", "estrag", "ajuste", "contagem"}, """
                        Perda ou ajuste de estoque:
                        1. Site: Operação → Estoque → registrar perda (motivo e quantidade) ou ajuste por contagem.
                        2. Fica pendente até alguém com permissão aprovar em Visão geral → Aprovações; só então baixa."""),
                new Entry(new String[]{"viagem", "motorista", "despach", "rota"}, """
                        Viagem de entrega:
                        1. Coordenador: app Entregas ou site Operação → Viagens → nova viagem (veículo e motorista).
                        2. Inclua os pedidos de entrega e libere a saída.
                        3. Motorista: no app Entregas, marca cada parada (entregue, ausente, recusa) e presta contas ao voltar."""),
                new Entry(new String[]{"combustivel", "abastec", "manutencao", "oficina", "veiculo", "frota"}, """
                        Veículos e gastos:
                        1. Site: Operação → Frota → abra o veículo (app Entregas: Veículos).
                        2. Lance abastecimento ou manutenção com valor e hodômetro.
                        3. A aprovação aparece em Visão geral → Aprovações."""),
                new Entry(new String[]{"despesa", "conta a pagar", "boleto", "luz", "aluguel"}, """
                        Despesa da empresa:
                        1. Site: Financeiro → Despesas → nova despesa (categoria, competência, valor).
                        2. Aprovada, entra em Financeiro → Contas a pagar; lá você registra o pagamento escolhendo a conta.
                        Aprovar e pagar são etapas separadas."""),
                new Entry(new String[]{"guia", "imposto", "folha", "salario", "contador"}, """
                        Guias e folha:
                        1. O contador prepara e envia pelo app Contábil.
                        2. O dono aprova em Visão geral → Aprovações (aprovar não paga).
                        3. Pagar: Financeiro → Guias (ou Folha) → registrar pagamento com a conta de saída."""),
                new Entry(new String[]{"nota fiscal", "nfe", "nf ", "fiscal"}, """
                        Nota fiscal: Financeiro → Notas fiscais. A transmissão real depende do provedor fiscal contratado;
                        sem ele, a nota fica pendente e NUNCA aparece como emitida."""),
                new Entry(new String[]{"funcionario", "acesso", "conta", "usuario", "permiss", "cargo"}, """
                        Funcionário e acesso aos apps:
                        1. Equipe → Funcionários → Novo (nome, cargo, unidade).
                        2. No funcionário: "Acesso aos apps → Criar conta e dar acesso". A senha temporária aparece uma
                           vez: entregue em mãos.
                        3. Ajustes finos: Equipe → Mapa de acessos (sempre com motivo).
                        4. Saiu ou perdeu o celular: Equipe → Pessoas → bloquear."""),
                new Entry(new String[]{"senha", "esqueci", "login", "entrar"}, """
                        Senha: no primeiro acesso cada pessoa troca a senha temporária. Esqueceu: o dono pede ao suporte a
                        redefinição (gera nova senha temporária); o acesso e o histórico continuam os mesmos."""),
                new Entry(new String[]{"meta"}, """
                        Metas: Relatórios → Metas → nova meta (medida, alvo e período). O andamento aparece lá e no
                        Início do app Patrão."""),
                new Entry(new String[]{"relatorio", "fechamento", "fechar o mes", "conferencia do mes", "resultado"}, """
                        Relatórios e fechamento:
                        • Relatórios → Relatório completo: resultado do período, com o caminho de cada número.
                        • Financeiro → Resultado e fechamento: fechar o mês e a "Conferência do mês com a operação"
                          (entregas, estoque, caixas e livro)."""),
                new Entry(new String[]{"chave", " ia ", "inteligencia", "deepseek", "claude"}, """
                        Chave da IA (só o dono): Inteligência → IA da gestão → "Configurar IA". Escolha o provedor, cole a
                        chave e defina o orçamento mensal. A chave é testada antes de salvar e fica cifrada; sem chave,
                        quem responde é este assistente interno."""));

        static String find(String q) {
            for (Entry e : ENTRIES) {
                for (String k : e.keys()) {
                    if (q.contains(k.startsWith(" ") ? k : " " + k)) {
                        return e.text();
                    }
                }
            }
            return null;
        }
    }
}
