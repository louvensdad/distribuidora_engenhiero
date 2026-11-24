package br.com.engenheiro.api.orders;

import br.com.engenheiro.api.identityaccess.domain.Actor;
import br.com.engenheiro.api.orders.DiscountRequestService.DecisionCommand;
import br.com.engenheiro.api.orders.DiscountRequestService.RequestCommand;
import br.com.engenheiro.api.orders.DiscountRequestService.RequestView;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RestController;

/** Solicitação de desconto fora da alçada (ORD-06, ADR-033). */
@RestController
public class DiscountRequestController {
    private final DiscountRequestService service;

    public DiscountRequestController(DiscountRequestService service) {
        this.service = service;
    }

    @GetMapping("/api/v1/orders/{id}/discount-requests")
    public ResponseEntity<Map<String, List<RequestView>>> list(Actor actor, @PathVariable UUID id) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(Map.of("items", service.forOrder(actor, id)));
    }

    @PostMapping("/api/v1/orders/{id}/discount-requests")
    public ResponseEntity<RequestView> request(Actor actor, @PathVariable UUID id,
                                               @RequestBody(required = false) RequestCommand body) {
        return ResponseEntity.status(HttpStatus.CREATED).cacheControl(CacheControl.noStore())
                .body(service.request(actor, id, body));
    }

    @PostMapping("/api/v1/discount-requests/{id}/decision")
    public ResponseEntity<RequestView> decide(Actor actor, @PathVariable UUID id,
                                              @RequestBody(required = false) DecisionCommand body) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.decide(actor, id, body));
    }

    @PostMapping("/api/v1/discount-requests/{id}/withdrawal")
    public ResponseEntity<RequestView> withdraw(Actor actor, @PathVariable UUID id) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.withdraw(actor, id));
    }
}
