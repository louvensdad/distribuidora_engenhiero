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

    /** Resposta e o período que ela de fato usou (citado, herdado da pergunta anterior ou o da tela). */
    public record Reply(String answer, List<AiService.ToolUse> tools, List<AiTools.Source> sources, List<String> limitations,
                        AiTools.Period period) {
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
        n = n.replaceAll("(\\d)/(\\d)", "$1x$2"); // datas "15/11/2026" viram "15x11x2026" (sobrevivem à limpeza)
        return " " + n.replaceAll("[^a-z0-9]+", " ").trim() + " ";
    }

    /**
     * Começo de palavra ("despesa" casa "despesas"). Palavra-chave simples com 7+ letras também casa com UM erro de
     * digitação ("despeza", "estoqe", "aprovaçao" sem cedilha já some na normalização).
     */
    static boolean any(String q, String... words) {
        for (String w : words) {
            if (q.contains(" " + w)) {
                return true;
            }
            if (w.length() >= 7 && w.indexOf(' ') < 0) {
                for (String tok : q.trim().split(" ")) {
                    if (tok.length() >= w.length() - 1 && typo(tok, w)) {
                        return true;
                    }
                }
            }
        }
        return false;
    }

    /** Token começa com a palavra a menos de UMA letra trocada, sobrando ou faltando. */
    static boolean typo(String tok, String w) {
        for (int len = w.length() - 1; len <= Math.min(tok.length(), w.length() + 1); len++) {
            if (distance(tok.substring(0, len), w) <= 1) {
                return true;
            }
        }
        return false;
    }

    /** Distância de edição com troca de letras vizinhas contando 1 ("faturamneto" × "faturamento"). */
    static int distance(String a, String b) {
        int[][] d = new int[a.length() + 1][b.length() + 1];
        for (int i = 0; i <= a.length(); i++) {
            d[i][0] = i;
        }
        for (int j = 0; j <= b.length(); j++) {
            d[0][j] = j;
        }
        for (int i = 1; i <= a.length(); i++) {
            for (int j = 1; j <= b.length(); j++) {
                int cost = a.charAt(i - 1) == b.charAt(j - 1) ? 0 : 1;
                d[i][j] = Math.min(Math.min(d[i - 1][j] + 1, d[i][j - 1] + 1), d[i - 1][j - 1] + cost);
                if (i > 1 && j > 1 && a.charAt(i - 1) == b.charAt(j - 2) && a.charAt(i - 2) == b.charAt(j - 1)) {
                    d[i][j] = Math.min(d[i][j], d[i - 2][j - 2] + 1);
                }
            }
        }
        return d[a.length()][b.length()];
    }

    /** Período citado na pergunta; sem citação, o período escolhido na tela. */
    AiTools.Period period(String q, AiTools.Period screen) {
        AiTools.Period p = cited(q);
        return p == null ? screen : p;
    }

    private static final Pattern DATE = Pattern.compile("\\b([0-3]?[0-9])x([01]?[0-9])(?:x((?:20)?[0-9]{2}))?\\b");
    private static final Pattern LAST_DAYS = Pattern.compile(" (?:ultimos|ultimas) ([0-9]{1,3}) (dias|semanas|meses) ");
    private static final Map<String, Integer> WORD_NUMBERS = Map.of("dois", 2, "duas", 2, "tres", 3, "quatro", 4,
            "cinco", 5, "seis", 6, "quinze", 15, "trinta", 30, "noventa", 90);

    /** Período escrito na pergunta, ou null quando ela não cita nenhum. */
    AiTools.Period cited(String q) {
        LocalDate today = LocalDate.ofInstant(clock.instant(), Journal.COMMERCIAL);
        for (Map.Entry<String, Integer> w : WORD_NUMBERS.entrySet()) {
            q = q.replace(" " + w.getKey() + " ", " " + w.getValue() + " ");
        }
        List<LocalDate> dates = new ArrayList<>();
        Matcher dm = DATE.matcher(q);
        while (dm.find() && dates.size() < 2) {
            try {
                int y = dm.group(3) == null ? today.getYear()
                        : Integer.parseInt(dm.group(3).length() == 2 ? "20" + dm.group(3) : dm.group(3));
                LocalDate d = LocalDate.of(y, Integer.parseInt(dm.group(2)), Integer.parseInt(dm.group(1)));
                if (dm.group(3) == null && d.isAfter(today)) {
                    d = d.minusYears(1); // "15/12" em janeiro é o dezembro que passou
                }
                dates.add(d);
            } catch (java.time.DateTimeException | NumberFormatException e) {
                // data impossível (31/02): ignora
            }
        }
        if (dates.size() == 2) {
            LocalDate a = dates.get(0).isBefore(dates.get(1)) ? dates.get(0) : dates.get(1);
            LocalDate b = dates.get(0).isBefore(dates.get(1)) ? dates.get(1) : dates.get(0);
            return new AiTools.Period(a, b.plusDays(1));
        }
        if (dates.size() == 1) {
            return new AiTools.Period(dates.get(0), dates.get(0).plusDays(1));
        }
        Matcher lm = LAST_DAYS.matcher(q);
        if (lm.find()) {
            int n = Math.max(1, Integer.parseInt(lm.group(1)));
            LocalDate from = switch (lm.group(2)) {
                case "semanas" -> today.minusWeeks(n).plusDays(1);
                case "meses" -> today.minusMonths(n).plusDays(1);
                default -> today.minusDays(n - 1L);
            };
            return new AiTools.Period(from, today.plusDays(1));
        }
        if (q.contains(" anteontem ")) {
            return new AiTools.Period(today.minusDays(2), today.minusDays(1));
        }
        if (any(q, "hoje")) {
            return new AiTools.Period(today, today.plusDays(1));
        }
        if (any(q, "ontem")) {
            return new AiTools.Period(today.minusDays(1), today);
        }
        if (q.contains(" semana passada ") || q.contains(" semana anterior ") || q.contains(" ultima semana ")) {
            LocalDate monday = today.minusDays(today.getDayOfWeek().getValue() - 1L).minusWeeks(1);
            return new AiTools.Period(monday, monday.plusWeeks(1));
        }
        if (any(q, "semana", "7 dias")) {
            return new AiTools.Period(today.minusDays(6), today.plusDays(1));
        }
        if (q.contains(" ano passado ") || q.contains(" ano anterior ") || q.contains(" ultimo ano ")) {
            LocalDate f = today.withDayOfYear(1).minusYears(1);
            return new AiTools.Period(f, f.plusYears(1));
        }
        if (any(q, "trimestre")) {
            LocalDate f = today.withDayOfMonth(1).withMonth((today.getMonthValue() - 1) / 3 * 3 + 1);
            if (q.contains(" trimestre passado ") || q.contains(" trimestre anterior ") || q.contains(" ultimo trimestre ")) {
                f = f.minusMonths(3);
            }
            return new AiTools.Period(f, f.plusMonths(3));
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
        if (q.contains(" este mes ") || q.contains(" neste mes ") || q.contains(" mes atual ") || q.contains(" do mes ")
                || q.contains(" no mes ")) {
            LocalDate f = today.withDayOfMonth(1);
            return new AiTools.Period(f, f.plusMonths(1));
        }
        return null;
    }

    enum Topic { PANORAMA, RESUMO, DESPESAS, VEICULO, CONTADOR, ESTOQUE, COMPARAR, META, APROVACOES, RECEBER, PAGAR,
        CLIENTES, PRODUTOS, PEDIDOS }

    Set<Topic> topics(String q) {
        Set<Topic> t = new LinkedHashSet<>();
        if (q.contains(" como esta a empresa ") || q.contains(" como estamos ") || q.contains(" como vai a empresa ")
                || q.contains(" como esta o negocio ") || q.contains(" como estao as coisas ") || any(q, "panorama",
                "visao geral", "resumo geral", "resumo do dia", "situacao geral", "alerta", "atencao", "o que preciso",
                "o que tenho que", "o que devo", "novidade", "prioridade", "bom dia", "boa tarde", "boa noite")) {
            t.add(Topic.PANORAMA);
        }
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
                "feixe", "acabou", "acabando", "falta de", "faltando", "sem estoque", "tem de ", "temos de ")) {
            t.add(Topic.ESTOQUE);
        }
        if (any(q, "meta", "objetivo", "alvo")) {
            t.add(Topic.META);
        }
        if (any(q, "aprova", "aprovac", "pendente", "pendencia", "esperando", "autoriz", "decidir", "conferir")) {
            t.add(Topic.APROVACOES);
        }
        if (any(q, "a receber", "receber de", "fiado", "fiados", "devendo", "deve ", "devem ", "devedor", "inadimpl",
                "a prazo", "em atraso", "atrasad", "cobrar", "cobranca", "quem deve", "me deve")) {
            t.add(Topic.RECEBER);
        }
        if (any(q, "a pagar", "pagar ", "boleto", "vencendo", "vence ", "vencem", "conta vencida", "contas vencidas",
                "fornecedor")) {
            t.add(Topic.PAGAR);
        }
        if (any(q, "melhor cliente", "melhores clientes", "maior cliente", "maiores clientes", "quem mais compra",
                "quem compra mais", "quem mais comprou", "ranking", "top cliente", "principais clientes", "clientes que mais")) {
            t.add(Topic.CLIENTES);
        }
        if (any(q, "mais vendido", "mais vende", "vende mais", "vendeu mais", "mais saiu", "sai mais", "saiu mais",
                "produto campeao", "produtos que mais", "produto que mais", "principais produtos", "carro chefe")) {
            t.add(Topic.PRODUTOS);
        }
        if (any(q, "pedidos em aberto", "pedido em aberto", "pedidos abertos", "pedidos pendentes", "pedido pendente",
                "pedidos para entregar", "para entregar", "falta entregar", "a entregar", "aguardando pagamento",
                "quantos pedidos", "pedidos parados", "pedidos de hoje", "pedidos esperando", "prontos para")) {
            t.add(Topic.PEDIDOS);
        }
        // "quem deve" é a receber, não pagar; "fornecedor que devo pagar" é pagar.
        if (t.contains(Topic.RECEBER) && t.contains(Topic.PAGAR) && !any(q, "a pagar", "boleto", "fornecedor")) {
            t.remove(Topic.PAGAR);
        }
        if (t.contains(Topic.VEICULO) && t.contains(Topic.DESPESAS)) {
            t.remove(Topic.DESPESAS); // "gasto do caminhão" é do veículo
        }
        if (t.contains(Topic.CLIENTES) || t.contains(Topic.PRODUTOS)) {
            t.remove(Topic.RESUMO); // "produto que mais vendeu" não é o resultado
            t.remove(Topic.VEICULO); // "carro chefe"
        }
        if (t.contains(Topic.COMPARAR)) {
            t.remove(Topic.RESUMO);
        }
        if (t.contains(Topic.PAGAR) || t.contains(Topic.RECEBER)) {
            t.remove(Topic.DESPESAS);
            t.remove(Topic.RESUMO);
        }
        if ((t.contains(Topic.CONTADOR) || t.contains(Topic.PEDIDOS) || t.contains(Topic.PAGAR) || t.contains(Topic.RECEBER))
                && !any(q, "aprova", "aprovac", "autoriz")) {
            t.remove(Topic.APROVACOES); // "pendente com o contador", "pedidos pendentes" não são a central
        }
        if (t.size() > 1) {
            t.remove(Topic.PANORAMA); // "bom dia, qual o lucro?" responde o lucro
        }
        return t;
    }

    static boolean isGreeting(String q) {
        return any(q, "oi", "ola", "bom dia", "boa tarde", "boa noite", "tudo bem", "e ai") && q.trim().split(" ").length <= 5;
    }

    static boolean isThanks(String q) {
        return any(q, "obrigad", "valeu", "brigad", "agradec") && q.trim().split(" ").length <= 6;
    }

    /** Pergunta que continua a anterior: "e no mês passado?", "e o lucro?", "e de ontem?". */
    static boolean isFollowUp(String q) {
        return q.startsWith(" e ") || q.startsWith(" mas ") || q.startsWith(" agora ") || q.startsWith(" tambem ")
                || q.startsWith(" quanto ao ") || q.startsWith(" e quanto ");
    }

    static boolean isHowTo(String q) {
        return any(q, "como ", "onde ", "o que faco", "o que eu faco", "ajuda", "passo", "ensina", "tutorial",
                "nao sei", "consigo", "posso ", "da pra", "e possivel");
    }

    // ---------------- resposta ----------------

    public Reply answer(Actor actor, String question, AiTools.Period screen) {
        return answer(actor, question, screen, null);
    }

    /**
     * @param previous pergunta anterior da mesma pessoa (conversa recente) ou null. Só serve para completar uma
     *                 pergunta curta que a continua ("e no mês passado?", "e o lucro?") — nunca é dado de resposta.
     */
    public Reply answer(Actor actor, String question, AiTools.Period screen, String previous) {
        String q = norm(question);
        String prev = previous == null || previous.isBlank() ? null : norm(previous);
        Set<Topic> topics = topics(q);
        List<AiService.ToolUse> used = new ArrayList<>();
        Set<AiTools.Source> sources = new LinkedHashSet<>();
        Set<String> limitations = new LinkedHashSet<>();
        StringBuilder out = new StringBuilder();

        AiTools.Period cited = cited(q);
        String context = q; // onde procurar placa, produto e cliente
        boolean continued = false;
        if (prev != null && !isHowTo(q) && !isThanks(q) && !isGreeting(q)) {
            Set<Topic> before = topics(prev);
            before.remove(Topic.PANORAMA);
            if (topics.isEmpty() && !before.isEmpty() && (cited != null || isFollowUp(q) || PLATE.matcher(q).find())) {
                topics = before;
                continued = true;
                context = q + prev.substring(1);
            } else if (!topics.isEmpty() && cited == null && (q.startsWith(" e ") || q.startsWith(" agora "))) {
                cited = cited(prev); // "e o lucro?" depois de "despesas de outubro" = lucro de outubro
                continued = cited != null;
            }
        }
        AiTools.Period p = cited != null ? cited : screen;
        if (continued) {
            limitations.add("Entendi como continuação da pergunta anterior (\"" + previous.strip() + "\").");
        }

        if (isThanks(q) && topics.isEmpty()) {
            return new Reply("Por nada! Quando precisar, é só perguntar — por exemplo \"como está a empresa?\" ou "
                    + "\"quem está devendo?\".", used, List.of(), List.of(), p);
        }
        String help = isHowTo(q) ? Help.find(q) : null;
        if (help != null) {
            out.append(help);
        }
        if (isGreeting(q) && topics.isEmpty()) {
            topics.add(Topic.PANORAMA);
        }
        if (help == null || topics.contains(Topic.APROVACOES) && !any(q, "como ")) {
            int answered = 0;
            for (Topic t : topics) {
                if (answered >= 4) {
                    limitations.add("Respondi só os 4 primeiros assuntos; pergunte o resto em seguida.");
                    break;
                }
                answered++;
                String part = switch (t) {
                    case PANORAMA -> (isGreeting(q) ? saudacao() + " " : "")
                            + panorama(actor, cited != null ? cited : mesAtual(), used, sources, limitations);
                    case RESUMO -> resumo(actor, p, used, sources, limitations);
                    case DESPESAS -> despesas(actor, p, used, sources, limitations);
                    case VEICULO -> veiculo(actor, context, p, used, sources, limitations);
                    case CONTADOR -> contador(actor, p, used, sources, limitations);
                    case ESTOQUE -> estoque(actor, context, p, used, sources, limitations);
                    case COMPARAR -> comparar(actor, p, used, sources, limitations);
                    case META -> metas(actor, p, used, sources, limitations);
                    case APROVACOES -> aprovacoes(actor, used, sources, limitations);
                    case RECEBER -> receber(actor, context, used, sources, limitations);
                    case PAGAR -> pagar(actor, used, sources, limitations);
                    case CLIENTES -> clientes(actor, p, used, sources, limitations);
                    case PRODUTOS -> produtos(actor, p, used, sources, limitations);
                    case PEDIDOS -> pedidos(actor, used, sources, limitations);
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
        return new Reply(out.toString(), used, new ArrayList<>(sources), new ArrayList<>(limitations), p);
    }

    static final String NAO_ENTENDI = """
            Não entendi o assunto. Eu respondo, com os números do sistema e a sua permissão:
            • visão geral: "como está a empresa?" (o que precisa da sua atenção hoje)
            • resultado: "qual o lucro deste mês?", "quanto vendemos ontem?", "vendas dos últimos 15 dias"
            • despesas: "gastos por categoria em outubro"
            • quem deve: "quem está devendo?", "quanto o Mercado Central deve?"
            • contas a pagar: "o que vence esta semana?"
            • pedidos: "pedidos em aberto", "o que falta entregar?"
            • melhores clientes e produtos: "quem mais compra?", "produto mais vendido do mês"
            • estoque e perdas: "quanto tem de cana caiana?", "o que está sem estoque?", "perdas da semana"
            • veículo: "gastos do caminhão ABC1D23"
            • contador: "o que está pendente com o contador?"
            • comparação: "compare com o mês passado" · metas: "como está a meta do mês?"
            • aprovações: "o que está esperando aprovação?"
            • como fazer: "como faço um pedido?", "como dou desconto?", "como fecho o caixa?"
            Depois de uma resposta, dá para continuar: "e no mês passado?", "e o lucro?\"""";

    private AiTools.Period mesAtual() {
        LocalDate f = LocalDate.ofInstant(clock.instant(), Journal.COMMERCIAL).withDayOfMonth(1);
        return new AiTools.Period(f, f.plusMonths(1));
    }

    private String saudacao() {
        int h = clock.instant().atZone(Journal.COMMERCIAL).getHour();
        return h < 12 ? "Bom dia!" : h < 18 ? "Boa tarde!" : "Boa noite!";
    }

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

    private static final Map<String, String[]> UNITS = Map.ofEntries(Map.entry("UNIDADE", new String[]{"unidade", "unidades"}),
            Map.entry("DUZIA", new String[]{"dúzia", "dúzias"}), Map.entry("FEIXE", new String[]{"feixe", "feixes"}),
            Map.entry("MACO", new String[]{"maço", "maços"}), Map.entry("CAIXA", new String[]{"caixa", "caixas"}),
            Map.entry("SACO", new String[]{"saco", "sacos"}), Map.entry("KG", new String[]{"kg", "kg"}),
            Map.entry("TONELADA", new String[]{"tonelada", "toneladas"}),
            Map.entry("CANA_DOIS", new String[]{"cana de 2", "canas de 2"}),
            Map.entry("CANA_TRES", new String[]{"cana de 3", "canas de 3"}),
            Map.entry("CANA_QUATRO", new String[]{"cana de 4", "canas de 4"}));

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

    private static final Set<String> GENERIC = Set.of("de", "da", "do", "das", "dos", "com", "sem", "kg", "und", "un",
            "tipo", "para", "unidade", "duzia", "feixe", "maco", "caixa", "saco");

    /** Itens cujo nome tem palavras citadas na pergunta; fica só com os de maior acerto (nenhum acerto = vazio). */
    static List<Map<String, Object>> matching(String q, List<Object> rows, String nameKey) {
        int best = 0;
        List<Map<String, Object>> hit = new ArrayList<>();
        for (Object o : rows) {
            Map<String, Object> m = map(o);
            int score = 0;
            for (String tok : norm(String.valueOf(m.get(nameKey))).trim().split(" ")) {
                if (tok.length() >= 3 && !GENERIC.contains(tok) && any(q, tok)) {
                    score++;
                }
            }
            if (score > 0 && score > best) {
                best = score;
                hit.clear();
            }
            if (score > 0 && score == best) {
                hit.add(m);
            }
        }
        return hit;
    }

    private String estoque(Actor a, String q, AiTools.Period p, List<AiService.ToolUse> u, Set<AiTools.Source> s,
                           Set<String> l) {
        boolean lossesOnly = any(q, "perda", "quebra", "estragou") && !any(q, "estoque", "quanto tem", "tem de ", "temos");
        List<Object> empty = List.of();
        if (!lossesOnly) {
            Map<String, Object> byProduct = run(a, "estoque_por_produto", Map.of(), p, u, s, l);
            if (byProduct != null) {
                List<Map<String, Object>> hit = matching(q, list(byProduct.get("produtos")), "produto");
                if (!hit.isEmpty()) {
                    StringBuilder b = new StringBuilder("Estoque agora:");
                    for (Map<String, Object> x : hit.subList(0, Math.min(10, hit.size()))) {
                        b.append("\n• ").append(x.get("produto"));
                        if (x.get("filial") != null) {
                            b.append(" (").append(x.get("filial")).append(")");
                        }
                        b.append(": ").append(num(x.get("disponivel"))).append(" ")
                                .append(unit(x.get("unidade"), x.get("disponivel"))).append(" disponíveis — ")
                                .append(num(x.get("fisico"))).append(" no físico, ").append(num(x.get("reservado")))
                                .append(" reservados");
                        if (new BigDecimal(String.valueOf(x.get("disponivel"))).signum() <= 0) {
                            b.append(" ⚠ sem estoque para vender: dê entrada pelo recebimento de mercadoria");
                        }
                    }
                    return b.toString();
                }
                empty = list(byProduct.get("sem_estoque_disponivel"));
            }
        }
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
        if (!empty.isEmpty()) {
            b.append(b.isEmpty() ? "" : "\n").append("Sem estoque disponível para vender:");
            for (Object o : empty.subList(0, Math.min(8, empty.size()))) {
                Map<String, Object> x = map(o);
                b.append("\n• ").append(x.get("produto"));
                if (x.get("filial") != null) {
                    b.append(" (").append(x.get("filial")).append(")");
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

    private static BigDecimal dec(Object v) {
        try {
            return v == null ? BigDecimal.ZERO : new BigDecimal(v.toString());
        } catch (NumberFormatException e) {
            return BigDecimal.ZERO;
        }
    }

    private static String data(Object iso) {
        try {
            return BR.format(LocalDate.parse(String.valueOf(iso)));
        } catch (java.time.DateTimeException e) {
            return String.valueOf(iso);
        }
    }

    /** "Como está a empresa?": o mês em números e só o que pede atenção (cada parte some sem permissão). */
    private String panorama(Actor a, AiTools.Period p, List<AiService.ToolUse> u, Set<AiTools.Source> s, Set<String> l) {
        Set<String> quiet = new LinkedHashSet<>(); // sem permissão para uma parte: ela só não aparece
        StringBuilder b = new StringBuilder("Panorama " + periodo(p) + ":");
        Map<String, Object> d = run(a, "consultar_resumo", range(p), p, u, s, quiet);
        if (d != null) {
            Map<String, Object> r = map(d.get("resultado"));
            b.append("\n• Vendas: ").append(brl(r.get("net_revenue"))).append(" · Despesas: ")
                    .append(brl(r.get("expenses_total"))).append(" · Lucro: ").append(brl(r.get("profit")));
            Map<String, Object> cash = map(d.get("caixa"));
            if (cash.get("available") != null) {
                b.append("\n• Caixa disponível agora: ").append(brl(cash.get("available")));
            }
        }
        List<String> alerts = new ArrayList<>();
        try {
            int n = approvals.center(a).items().size();
            u.add(new AiService.ToolUse("central_de_aprovacoes", "aprovações", Map.of(), true, null));
            if (n > 0) {
                s.add(new AiTools.Source("central_de_aprovacoes", "Aprovações", "/overview/approvals"));
                alerts.add(n + " item(ns) esperando a sua aprovação (Visão geral → Aprovações)");
            }
        } catch (ApiException e) {
            u.add(new AiService.ToolUse("central_de_aprovacoes", "aprovações", Map.of(), false, e.code().name()));
        }
        Map<String, Object> rec = run(a, "contas_a_receber", Map.of(), p, u, s, quiet);
        if (rec != null && dec(rec.get("total_vencido")).signum() > 0) {
            long n = list(rec.get("por_cliente")).stream().filter(c -> dec(map(c).get("vencido")).signum() > 0).count();
            alerts.add(brl(rec.get("total_vencido")) + " vencido com " + n + " cliente(s) — pergunte \"quem está devendo?\"");
        }
        Map<String, Object> pay = run(a, "contas_a_pagar", Map.of(), p, u, s, quiet);
        if (pay != null) {
            if (dec(pay.get("vencido")).signum() > 0) {
                alerts.add(brl(pay.get("vencido")) + " em contas a pagar VENCIDAS");
            }
            if (dec(pay.get("vence_em_7_dias")).signum() > 0) {
                alerts.add(brl(pay.get("vence_em_7_dias")) + " a pagar nos próximos 7 dias");
            }
        }
        Map<String, Object> ord = run(a, "pedidos_em_aberto", Map.of(), p, u, s, quiet);
        if (ord != null && dec(ord.get("total_de_pedidos")).signum() > 0) {
            alerts.add(ord.get("total_de_pedidos") + " pedido(s) em aberto, " + ord.get("aguardando_pagamento")
                    + " aguardando pagamento");
        }
        Map<String, Object> st = run(a, "estoque_por_produto", Map.of(), p, u, s, quiet);
        if (st != null) {
            List<Object> out = list(st.get("sem_estoque_disponivel"));
            if (!out.isEmpty()) {
                alerts.add("sem estoque para vender: " + String.join(", ", out.stream().limit(4)
                        .map(o -> String.valueOf(map(o).get("produto"))).toList()) + (out.size() > 4 ? " e outros" : ""));
            }
        }
        if (d == null && rec == null && pay == null && ord == null && st == null) {
            return "Você não tem permissão para ver os números da empresa. Posso explicar como fazer as coisas: "
                    + "pergunte \"como faço um pedido?\".";
        }
        if (alerts.isEmpty()) {
            b.append("\nNada pedindo a sua atenção agora.");
        } else {
            b.append("\nPrecisa de atenção:");
            alerts.forEach(x -> b.append("\n• ").append(x));
        }
        return b.toString();
    }

    private String receber(Actor a, String q, List<AiService.ToolUse> u, Set<AiTools.Source> s, Set<String> l) {
        Map<String, Object> d = run(a, "contas_a_receber", Map.of(), null, u, s, l);
        if (d == null) {
            return "Você não tem permissão para ver as contas a receber.";
        }
        List<Object> all = list(d.get("por_cliente"));
        List<Map<String, Object>> hit = matching(q, all, "cliente");
        if (!hit.isEmpty()) {
            StringBuilder b = new StringBuilder();
            for (Map<String, Object> c : hit.subList(0, Math.min(5, hit.size()))) {
                b.append(b.isEmpty() ? "" : "\n").append(c.get("cliente")).append(" deve ").append(brl(c.get("em_aberto")))
                        .append(" em ").append(c.get("parcelas")).append(" parcela(s)");
                if (dec(c.get("vencido")).signum() > 0) {
                    b.append(", sendo ").append(brl(c.get("vencido"))).append(" VENCIDO (desde ")
                            .append(data(c.get("vencimento_mais_antigo"))).append(")");
                } else {
                    b.append(", nada vencido; próximo vencimento ").append(data(c.get("vencimento_mais_antigo")));
                }
                b.append(".");
            }
            return b.toString();
        }
        if (all.isEmpty()) {
            return "Nenhum cliente devendo: não há venda a prazo em aberto."
                    + (dec(d.get("cartao_a_receber")).signum() > 0 ? " De cartão, a receber: " + brl(d.get("cartao_a_receber")) + "." : "");
        }
        StringBuilder b = new StringBuilder("Clientes devendo: " + brl(d.get("total_clientes")));
        if (dec(d.get("total_vencido")).signum() > 0) {
            b.append(" (").append(brl(d.get("total_vencido"))).append(" já vencido)");
        }
        for (Object o : all.subList(0, Math.min(8, all.size()))) {
            Map<String, Object> c = map(o);
            b.append("\n• ").append(c.get("cliente")).append(": ").append(brl(c.get("em_aberto")));
            if (dec(c.get("vencido")).signum() > 0) {
                b.append(" — ").append(brl(c.get("vencido"))).append(" vencido desde ").append(data(c.get("vencimento_mais_antigo")));
            }
        }
        if (all.size() > 8) {
            b.append("\n… e mais ").append(all.size() - 8).append(" cliente(s).");
        }
        if (dec(d.get("cartao_a_receber")).signum() > 0) {
            b.append("\nDe cartão (operadora), a receber: ").append(brl(d.get("cartao_a_receber"))).append(".");
        }
        b.append("\nDar baixa: Financeiro → Contas a receber.");
        return b.toString();
    }

    private String pagar(Actor a, List<AiService.ToolUse> u, Set<AiTools.Source> s, Set<String> l) {
        Map<String, Object> d = run(a, "contas_a_pagar", Map.of(), null, u, s, l);
        if (d == null) {
            return "Você não tem permissão para ver as contas a pagar.";
        }
        List<Object> all = list(d.get("contas"));
        if (all.isEmpty()) {
            return "Nenhuma conta a pagar em aberto.";
        }
        StringBuilder b = new StringBuilder("Contas a pagar em aberto: " + brl(d.get("total_em_aberto")));
        if (dec(d.get("vencido")).signum() > 0) {
            b.append("\n⚠ Vencido: ").append(brl(d.get("vencido")));
        }
        b.append("\nVence nos próximos 7 dias: ").append(brl(d.get("vence_em_7_dias")));
        for (Object o : all.subList(0, Math.min(8, all.size()))) {
            Map<String, Object> c = map(o);
            b.append("\n• ").append(c.get("descricao"));
            if (c.get("fornecedor") != null) {
                b.append(" (").append(c.get("fornecedor")).append(")");
            }
            b.append(" — ").append(brl(c.get("saldo")));
            if (c.get("vencimento") != null) {
                b.append(", vence ").append(data(c.get("vencimento")));
            }
        }
        if (all.size() > 8) {
            b.append("\n… e mais ").append(all.size() - 8).append(".");
        }
        b.append("\nPagar: Financeiro → Contas a pagar (escolha a conta de saída).");
        return b.toString();
    }

    private String clientes(Actor a, AiTools.Period p, List<AiService.ToolUse> u, Set<AiTools.Source> s, Set<String> l) {
        Map<String, Object> d = run(a, "ranking_clientes", range(p), p, u, s, l);
        if (d == null) {
            return "Você não tem permissão para ver o ranking de clientes.";
        }
        List<Object> all = list(d.get("clientes"));
        if (all.isEmpty()) {
            return "Nenhuma venda concluída " + periodo(p) + ", então ainda não há ranking de clientes.";
        }
        StringBuilder b = new StringBuilder("Clientes que mais compraram " + periodo(p) + " (receita líquida):");
        for (Object o : all.subList(0, Math.min(5, all.size()))) {
            Map<String, Object> c = map(o);
            b.append("\n").append(c.get("posicao")).append(". ").append(c.get("cliente")).append(" — ")
                    .append(brl(c.get("receita_liquida"))).append(", ").append(c.get("pedidos")).append(" pedido(s)");
            if (c.get("quantidade") != null && d.get("unidade_de_quantidade") != null) {
                b.append(", ").append(num(c.get("quantidade"))).append(" ")
                        .append(unit(d.get("unidade_de_quantidade"), c.get("quantidade")));
            }
        }
        b.append("\nOutras medidas (volume, pontualidade, devoluções): Relatórios → Melhores clientes.");
        return b.toString();
    }

    private String produtos(Actor a, AiTools.Period p, List<AiService.ToolUse> u, Set<AiTools.Source> s, Set<String> l) {
        Map<String, Object> d = run(a, "ranking_produtos", range(p), p, u, s, l);
        if (d == null) {
            return "Você não tem permissão para ver as vendas por produto.";
        }
        List<Object> all = list(d.get("produtos"));
        if (all.isEmpty()) {
            return "Nenhuma venda concluída " + periodo(p) + ".";
        }
        StringBuilder b = new StringBuilder("Produtos mais vendidos " + periodo(p) + ":");
        for (Object o : all.subList(0, Math.min(5, all.size()))) {
            Map<String, Object> x = map(o);
            b.append("\n").append(x.get("posicao")).append(". ").append(x.get("produto")).append(" — ")
                    .append(num(x.get("quantidade"))).append(" ").append(unit(x.get("unidade"), x.get("quantidade")))
                    .append(", ").append(brl(x.get("receita_liquida"))).append(" em ").append(x.get("pedidos"))
                    .append(" pedido(s)");
        }
        return b.toString();
    }

    private static String situacaoPedido(Object st) {
        return switch (String.valueOf(st)) {
            case "CONFIRMED" -> "confirmado";
            case "READY" -> "pronto";
            case "PARTIALLY_FULFILLED" -> "entregue em parte";
            default -> String.valueOf(st).toLowerCase(Locale.ROOT);
        };
    }

    private String pedidos(Actor a, List<AiService.ToolUse> u, Set<AiTools.Source> s, Set<String> l) {
        Map<String, Object> d = run(a, "pedidos_em_aberto", Map.of(), null, u, s, l);
        if (d == null) {
            return "Você não tem permissão para ver os pedidos.";
        }
        List<Object> all = list(d.get("pedidos"));
        if (all.isEmpty()) {
            return "Nenhum pedido em aberto: tudo o que foi vendido já saiu.";
        }
        StringBuilder b = new StringBuilder(d.get("total_de_pedidos") + " pedido(s) em aberto");
        if (dec(d.get("aguardando_pagamento")).signum() > 0) {
            b.append(", ").append(d.get("aguardando_pagamento")).append(" aguardando pagamento (")
                    .append(brl(d.get("saldo_a_receber"))).append(")");
        }
        b.append(":");
        for (Object o : all.subList(0, Math.min(8, all.size()))) {
            Map<String, Object> x = map(o);
            b.append("\n• Nº ").append(x.get("numero")).append(" ").append(x.get("cliente")).append(" (")
                    .append(x.get("tipo")).append(", ").append(situacaoPedido(x.get("situacao"))).append(") — ")
                    .append(brl(x.get("total")));
            if (dec(x.get("falta_pagar")).signum() > 0) {
                b.append(", falta pagar ").append(brl(x.get("falta_pagar")));
            }
        }
        if (all.size() > 8) {
            b.append("\n… e mais ").append(all.size() - 8).append(".");
        }
        b.append("\nAbra em Vendas → Pedidos (app Retirada: Pedidos).");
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
