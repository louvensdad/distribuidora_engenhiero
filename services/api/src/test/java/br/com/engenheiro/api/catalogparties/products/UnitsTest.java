package br.com.engenheiro.api.catalogparties.products;

import static org.assertj.core.api.Assertions.assertThat;

import java.math.BigDecimal;
import org.junit.jupiter.api.Test;

/** ADR-045: as pilhas de cana do cliente são medidas aceitas, com o nome que ele usa. */
class UnitsTest {
    @Test
    void pilhasDeCanaSaoMedidasComONomeDoCliente() {
        assertThat(Units.valid("CANA_DOIS")).isTrue();
        assertThat(Units.valid("CANA_TRES")).isTrue();
        assertThat(Units.valid("CANA_QUATRO")).isTrue();
        assertThat(Units.quantity(BigDecimal.ONE, "CANA_DOIS")).isEqualTo("1 cana de 2");
        assertThat(Units.quantity(new BigDecimal("5"), "CANA_QUATRO")).isEqualTo("5 canas de 4");
        // A cana chega bruta: pilha é medida só de venda.
        assertThat(Units.saleOnly("CANA_TRES")).isTrue();
        assertThat(Units.saleOnly("DUZIA")).isFalse();
        assertThat(Units.plural("DUZIA")).isEqualTo("dúzias");
        // O banco só aceita letras e sublinhado no código da medida (CHECK ^[A-Z_]{2,20}$).
        assertThat(Units.ALL).allMatch(u -> u.matches("^[A-Z_]{2,20}$"));
    }
}
