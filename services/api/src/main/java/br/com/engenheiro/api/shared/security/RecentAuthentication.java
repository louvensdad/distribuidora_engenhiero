package br.com.engenheiro.api.shared.security;

import br.com.engenheiro.api.shared.web.ApiException;
import br.com.engenheiro.api.shared.web.ApiProblem.FieldError;
import br.com.engenheiro.api.shared.web.ErrorCode;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.List;
import org.springframework.stereotype.Component;
import org.springframework.web.context.request.RequestAttributes;
import org.springframework.web.context.request.RequestContextHolder;

/**
 * Alterações sensíveis (contas e convites de patrão, ADR-039) exigem que a pessoa tenha entrado há pouco: o
 * {@code auth_time} do token (momento do último login no provedor) precisa ter no máximo 15 minutos. Sem isso, a API
 * responde 403 com o campo {@code reauth} — site e app levam a pessoa a entrar de novo e repetir a ação.
 */
@Component
public class RecentAuthentication {
    public static final String AUTH_TIME_ATTRIBUTE = RecentAuthentication.class.getName() + ".authTime";
    static final Duration WINDOW = Duration.ofMinutes(15);
    private final Clock clock;

    public RecentAuthentication(Clock clock) {
        this.clock = clock;
    }

    public void require(String what) {
        RequestAttributes attrs = RequestContextHolder.getRequestAttributes();
        Object v = attrs == null ? null : attrs.getAttribute(AUTH_TIME_ATTRIBUTE, RequestAttributes.SCOPE_REQUEST);
        Instant authTime = v instanceof Instant i ? i : null;
        if (authTime == null || authTime.isBefore(clock.instant().minus(WINDOW))) {
            throw new ApiException(ErrorCode.FORBIDDEN, "Confirme sua identidade: entre de novo para " + what + ".",
                    List.of(new FieldError("reauth", "Entrada recente necessária (até 15 minutos)")));
        }
    }
}
