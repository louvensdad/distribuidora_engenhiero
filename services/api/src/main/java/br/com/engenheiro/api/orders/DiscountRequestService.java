package br.com.engenheiro.api.orders;

import br.com.engenheiro.api.audit.AuditService;
import br.com.engenheiro.api.identityaccess.domain.Actor;
import br.com.engenheiro.api.orders.OrderService.LineRow;
import br.com.engenheiro.api.orders.OrderService.Row;
import br.com.engenheiro.api.shared.ids.Ids;
import br.com.engenheiro.api.shared.values.Decimals;
import br.com.engenheiro.api.shared.values.Text;
import br.com.engenheiro.api.shared.web.ApiException;
import br.com.engenheiro.api.shared.web.ApiProblem.FieldError;
import br.com.engenheiro.api.shared.web.ErrorCode;
import java.math.BigDecimal;
import java.time.OffsetDateTime;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import tools.jackson.core.type.TypeReference;
import tools.jackson.databind.json.JsonMapper;

/**
 * Solicitação de desconto fora da alçada (ORD-06, ADR-033). Quem vende pede um desconto maior para um pedido que ainda
 * não tem pagamento nem entrega; quem tem alçada para o total pedido — outra pessoa — aprova (o desconto é aplicado ao
 * pedido) ou recusa com motivo. Dentro da alçada de quem pede, o desconto é aplicado na hora. Nada muda em estoque ou
 * no livro: receita e desconto só são reconhecidos no cumprimento.
 */
@Service
public class DiscountRequestService {
    public record LineDiscount(int line_no, String discount) {
    }

    public record RequestCommand(List<LineDiscount> lines, String reason) {
    }

    public record DecisionCommand(Boolean approve, String note) {
    }

    public record RequestView(UUID id, UUID order_id, long order_number, String order_type, String state,
                              String current_discount, String requested_total, List<LineDiscount> lines, String reason,
                              String requested_by_name, OffsetDateTime requested_at, String decided_by_name,
                              OffsetDateTime decided_at, String decision_note, boolean can_decide,
                              boolean requested_by_me) {
    }

    record ReqRow(UUID id, UUID organizationId, UUID orderId, long orderNumber, String orderType, String state,
                  BigDecimal currentDiscount, BigDecimal requestedTotal, String lines, String reason, UUID requestedBy,
                  String requestedByName, OffsetDateTime requestedAt, String decidedByName, OffsetDateTime decidedAt,
                  String decisionNote) {
    }

    private static final String SELECT = """
            SELECT r.id, r.organization_id, r.order_id, o.number AS order_number, o.type AS order_type, r.state,
                   r.current_discount, r.requested_total, CAST(r.lines AS text) AS lines, r.reason, r.requested_by,
                   rb.display_name AS requested_by_name, r.requested_at, db.display_name AS decided_by_name,
                   r.decided_at, r.decision_note
              FROM discount_requests r JOIN orders o ON o.id = r.order_id
              JOIN app_users rb ON rb.id = r.requested_by LEFT JOIN app_users db ON db.id = r.decided_by
            """;

    private final JdbcClient jdbc;
    private final OrderService orders;
    private final AuditService audit;
    private final JsonMapper json;

    public DiscountRequestService(JdbcClient jdbc, OrderService orders, AuditService audit, JsonMapper json) {
        this.jdbc = jdbc;
        this.orders = orders;
        this.audit = audit;
        this.json = json;
    }

    // ---------------- pedir ----------------
    @Transactional
    public RequestView request(Actor actor, UUID orderId, RequestCommand cmd) {
        Row o = orders.lockRow(actor, orderId, "create");
        List<LineRow> lines = orders.lines(o.id());
        requireEditable(o, lines);
        List<FieldError> errors = new ArrayList<>();
        String reason = Text.trim(cmd == null ? null : cmd.reason());
        if (reason == null || reason.length() < 3 || reason.length() > 500) {
            errors.add(new FieldError("reason", "Explique o motivo (3 a 500 caracteres)"));
        }
        Map<Integer, BigDecimal> wanted = new HashMap<>();
        List<LineDiscount> in = cmd == null || cmd.lines() == null ? List.of() : cmd.lines();
        if (in.isEmpty()) {
            errors.add(new FieldError("lines", "Informe o desconto de pelo menos uma linha"));
        }
        Set<Integer> seen = new HashSet<>();
        for (int i = 0; i < in.size(); i++) {
            LineDiscount ld = in.get(i);
            String f = "lines[" + i + "]";
            LineRow l = lines.stream().filter(x -> x.lineNo() == ld.line_no()).findFirst().orElse(null);
            if (l == null || !seen.add(ld.line_no())) {
                errors.add(new FieldError(f + ".line_no", "Linha inexistente ou repetida"));
                continue;
            }
            BigDecimal d = Decimals.parse(ld.discount(), Decimals.MONEY_SCALE, true, f + ".discount", errors);
            if (d == null) {
                continue;
            }
            if (d.compareTo(l.gross()) > 0) {
                errors.add(new FieldError(f + ".discount", "Desconto maior que o valor do item"));
                continue;
            }
            wanted.put(l.lineNo(), Decimals.money(d));
        }
        if (!errors.isEmpty()) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "Corrija os campos indicados.", errors);
        }
        List<LineDiscount> finalLines = new ArrayList<>();
        BigDecimal total = BigDecimal.ZERO;
        for (LineRow l : lines) {
            BigDecimal d = wanted.getOrDefault(l.lineNo(), l.discount());
            finalLines.add(new LineDiscount(l.lineNo(), Decimals.moneyStr(d)));
            total = total.add(d);
        }
        if (total.compareTo(o.discountTotal()) <= 0) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "Corrija os campos indicados.",
                    List.of(new FieldError("lines", "O desconto pedido precisa ser maior que o atual ("
                            + Decimals.moneyStr(o.discountTotal()) + ")")));
        }
        boolean open = jdbc.sql("SELECT count(*) FROM discount_requests WHERE order_id = :o AND state = 'PENDING'")
                .param("o", o.id()).query(Integer.class).single() > 0;
        if (open) {
            throw new ApiException(ErrorCode.INVALID_TRANSITION, "Já existe uma solicitação de desconto aberta para este pedido.");
        }
        UUID id = Ids.newId();
        String resource = OrderService.resource(o.type());
        boolean ownLimit = orders.withinDiscountLimit(actor, resource, total);
        jdbc.sql("""
                        INSERT INTO discount_requests (id, organization_id, order_id, state, current_discount,
                                                       requested_total, lines, reason, requested_by, decided_by,
                                                       decided_at, decision_note)
                        VALUES (:id, :org, :o, :st, :cur, :tot, CAST(:l AS jsonb), :r, :by, :db, :da, :dn)
                        """)
                .param("id", id).param("org", o.organizationId()).param("o", o.id())
                .param("st", ownLimit ? "APPROVED" : "PENDING").param("cur", o.discountTotal()).param("tot", total)
                .param("l", json.writeValueAsString(finalLines)).param("r", reason).param("by", actor.userId())
                .param("db", ownLimit ? actor.userId() : null)
                .param("da", ownLimit ? OffsetDateTime.now() : null)
                .param("dn", ownLimit ? "Dentro da alçada de quem pediu" : null).update();
        audit.record(OrderService.entry(actor, "orders.discount.request", o.id(), Map.of("number", o.number(),
                "request_id", id.toString(), "from", Decimals.moneyStr(o.discountTotal()),
                "to", Decimals.moneyStr(total), "within_own_limit", ownLimit)));
        if (ownLimit) {
            apply(actor, o, finalLines, total, id);
        }
        return view(actor, find(id));
    }

    // ---------------- decidir ----------------
    @Transactional
    public RequestView decide(Actor actor, UUID id, DecisionCommand cmd) {
        ReqRow r = jdbc.sql(SELECT + " WHERE r.id = :id AND r.organization_id = :org FOR UPDATE OF r")
                .param("id", id).param("org", actor.organizationId()).query(ReqRow.class).optional().orElse(null);
        if (r == null) {
            throw ApiException.notFound();
        }
        Row o = orders.lockRow(actor, r.orderId(), "edit_draft");
        if (!r.state().equals("PENDING")) {
            throw new ApiException(ErrorCode.INVALID_TRANSITION, "Esta solicitação já foi decidida.");
        }
        if (r.requestedBy().equals(actor.userId())) {
            throw new ApiException(ErrorCode.FORBIDDEN, "Outra pessoa, com alçada, precisa decidir o seu pedido de desconto.");
        }
        if (cmd == null || cmd.approve() == null) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "Corrija os campos indicados.",
                    List.of(new FieldError("approve", "Informe se aprova ou recusa")));
        }
        String note = Text.trim(cmd.note());
        if (note != null && note.length() > 500) {
            throw new ApiException(ErrorCode.VALIDATION_ERROR, "Corrija os campos indicados.",
                    List.of(new FieldError("note", "Até 500 caracteres")));
        }
        if (!cmd.approve()) {
            if (note == null) {
                throw new ApiException(ErrorCode.VALIDATION_ERROR, "Corrija os campos indicados.",
                        List.of(new FieldError("note", "Diga o motivo da recusa")));
            }
            close(r.id(), "REJECTED", actor.userId(), note);
            audit.record(OrderService.entry(actor, "orders.discount.reject", o.id(), Map.of("number", o.number(),
                    "request_id", r.id().toString(), "requested", Decimals.moneyStr(r.requestedTotal()))));
            return view(actor, find(id));
        }
        orders.requireDiscountWithinLimit(actor, OrderService.resource(o.type()), r.requestedTotal());
        requireEditable(o, orders.lines(o.id()));
        if (o.discountTotal().compareTo(r.currentDiscount()) != 0) {
            throw new ApiException(ErrorCode.INVALID_TRANSITION,
                    "O desconto do pedido mudou depois do pedido de desconto. Recuse e peça de novo.");
        }
        List<LineDiscount> lines = parseLines(r.lines());
        close(r.id(), "APPROVED", actor.userId(), note);
        audit.record(OrderService.entry(actor, "orders.discount.approve", o.id(), Map.of("number", o.number(),
                "request_id", r.id().toString(), "from", Decimals.moneyStr(r.currentDiscount()),
                "to", Decimals.moneyStr(r.requestedTotal()))));
        apply(actor, o, lines, r.requestedTotal(), r.id());
        return view(actor, find(id));
    }

    // ---------------- desistir ----------------
    @Transactional
    public RequestView withdraw(Actor actor, UUID id) {
        ReqRow r = jdbc.sql(SELECT + " WHERE r.id = :id AND r.organization_id = :org FOR UPDATE OF r")
                .param("id", id).param("org", actor.organizationId()).query(ReqRow.class).optional().orElse(null);
        if (r == null || !r.requestedBy().equals(actor.userId())) {
            throw ApiException.notFound(); // só quem pediu desiste; para os demais, a solicitação não existe aqui
        }
        if (!r.state().equals("PENDING")) {
            throw new ApiException(ErrorCode.INVALID_TRANSITION, "Esta solicitação já foi decidida.");
        }
        Row o = orders.lockRow(actor, r.orderId(), "create");
        close(r.id(), "WITHDRAWN", actor.userId(), null);
        audit.record(OrderService.entry(actor, "orders.discount.withdraw", o.id(), Map.of("number", o.number(),
                "request_id", r.id().toString())));
        return view(actor, find(id));
    }

    // ---------------- consultar ----------------
    @Transactional(readOnly = true)
    public List<RequestView> forOrder(Actor actor, UUID orderId) {
        orders.get(actor, orderId); // mesmo escopo e mesma negação da tela do pedido
        return jdbc.sql(SELECT + " WHERE r.order_id = :o ORDER BY r.requested_at DESC").param("o", orderId)
                .query(ReqRow.class).list().stream().map(r -> view(actor, r)).toList();
    }

    /** Pendentes que o ator pode decidir (para a central de aprovações): tem edit_draft no registro, não pediu. */
    @Transactional(readOnly = true)
    public List<RequestView> pendingFor(Actor actor) {
        List<RequestView> out = new ArrayList<>();
        for (ReqRow r : jdbc.sql(SELECT + " WHERE r.organization_id = :org AND r.state = 'PENDING' "
                        + "ORDER BY r.requested_at LIMIT 100").param("org", actor.organizationId())
                .query(ReqRow.class).list()) {
            if (!r.requestedBy().equals(actor.userId()) && orders.canOnRecord(actor, r.orderId(), "edit_draft")) {
                out.add(view(actor, r));
            }
        }
        return out;
    }

    // ---------------- internos ----------------
    private static void requireEditable(Row o, List<LineRow> lines) {
        boolean touched = lines.stream().anyMatch(l -> l.fulfilledBaseQty().signum() > 0 || l.cancelledBaseQty().signum() > 0);
        if (!Set.of("CONFIRMED", "READY").contains(o.state()) || touched) {
            throw new ApiException(ErrorCode.INVALID_TRANSITION, "Desconto só em pedido ainda não entregue nem cancelado.");
        }
        if (o.paidAmount().signum() != 0 || o.pendingAmount().signum() != 0 || o.onAccount().signum() != 0) {
            throw new ApiException(ErrorCode.INVALID_TRANSITION,
                    "O pedido já tem pagamento registrado: o desconto precisa ser decidido antes de receber.");
        }
    }

    private void apply(Actor actor, Row o, List<LineDiscount> lines, BigDecimal total, UUID requestId) {
        for (LineDiscount ld : lines) {
            jdbc.sql("UPDATE order_lines SET discount = :d, net = gross - :d WHERE order_id = :o AND line_no = :n")
                    .param("d", new BigDecimal(ld.discount())).param("o", o.id()).param("n", ld.line_no()).update();
        }
        jdbc.sql("""
                        UPDATE orders SET discount_total = :d, total = gross_total - :d, version = version + 1
                         WHERE id = :id
                        """).param("d", total).param("id", o.id()).update();
        audit.record(OrderService.entry(actor, "orders.discount.applied", o.id(), Map.of("number", o.number(),
                "request_id", requestId.toString(), "discount", Decimals.moneyStr(total),
                "total", Decimals.moneyStr(o.grossTotal().subtract(total)))));
    }

    private void close(UUID id, String state, UUID by, String note) {
        jdbc.sql("""
                        UPDATE discount_requests SET state = :s, decided_by = :by, decided_at = now(), decision_note = :n
                         WHERE id = :id
                        """).param("s", state).param("by", by).param("n", note).param("id", id).update();
    }

    private List<LineDiscount> parseLines(String raw) {
        return json.readValue(raw, new TypeReference<List<LineDiscount>>() {
        });
    }

    private ReqRow find(UUID id) {
        return jdbc.sql(SELECT + " WHERE r.id = :id").param("id", id).query(ReqRow.class).single();
    }

    private RequestView view(Actor actor, ReqRow r) {
        boolean canDecide = r.state().equals("PENDING") && !r.requestedBy().equals(actor.userId())
                && orders.canOnRecord(actor, r.orderId(), "edit_draft")
                && orders.withinDiscountLimit(actor, OrderService.resource(r.orderType()), r.requestedTotal());
        return new RequestView(r.id(), r.orderId(), r.orderNumber(), r.orderType(), r.state(),
                Decimals.moneyStr(r.currentDiscount()), Decimals.moneyStr(r.requestedTotal()), parseLines(r.lines()),
                r.reason(), r.requestedByName(), r.requestedAt(), r.decidedByName(), r.decidedAt(), r.decisionNote(),
                canDecide, r.requestedBy().equals(actor.userId()));
    }
}
