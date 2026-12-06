package br.com.engenheiro.api.ai;

import static org.assertj.core.api.Assertions.assertThat;

import br.com.engenheiro.api.ai.InternalAssistant.Topic;
import java.time.Clock;
import java.time.LocalDate;
import java.time.ZoneId;
import java.time.ZonedDateTime;
import org.junit.jupiter.api.Test;

/** Entendimento do assistente interno: assuntos, erros de digitação e períodos (sem banco). */
class InternalAssistantTest {
    // Sexta-feira, 04/12/2026, 10h em São Paulo.
    final Clock clock = Clock.fixed(ZonedDateTime.of(2026, 12, 4, 10, 0, 0, 0, ZoneId.of("America/Sao_Paulo")).toInstant(),
            ZoneId.of("America/Sao_Paulo"));
    final InternalAssistant a = new InternalAssistant(null, null, null, clock);

    AiTools.Period p(String q) {
        return a.cited(InternalAssistant.norm(q));
    }

    @Test
    void assuntosNovos() {
        assertThat(a.topics(InternalAssistant.norm("Quem está devendo?"))).containsExactly(Topic.RECEBER);
        assertThat(a.topics(InternalAssistant.norm("quanto o Mercado Central me deve"))).containsExactly(Topic.RECEBER);
        assertThat(a.topics(InternalAssistant.norm("o que vence esta semana?"))).containsExactly(Topic.PAGAR);
        assertThat(a.topics(InternalAssistant.norm("contas a pagar"))).containsExactly(Topic.PAGAR);
        assertThat(a.topics(InternalAssistant.norm("pedidos pendentes"))).containsExactly(Topic.PEDIDOS);
        assertThat(a.topics(InternalAssistant.norm("o que falta entregar?"))).containsExactly(Topic.PEDIDOS);
        assertThat(a.topics(InternalAssistant.norm("quem mais compra?"))).containsExactly(Topic.CLIENTES);
        assertThat(a.topics(InternalAssistant.norm("qual o produto mais vendido do mês"))).containsExactly(Topic.PRODUTOS);
        assertThat(a.topics(InternalAssistant.norm("como está a empresa?"))).containsExactly(Topic.PANORAMA);
        assertThat(a.topics(InternalAssistant.norm("bom dia, qual o lucro?"))).containsExactly(Topic.RESUMO);
        assertThat(a.topics(InternalAssistant.norm("quanto tem de cana caiana?"))).containsExactly(Topic.ESTOQUE);
        assertThat(a.topics(InternalAssistant.norm("o que está sem estoque"))).containsExactly(Topic.ESTOQUE);
        // os de antes continuam
        assertThat(a.topics(InternalAssistant.norm("gastos do caminhão ABC1D23"))).containsExactly(Topic.VEICULO);
        assertThat(a.topics(InternalAssistant.norm("o que está esperando aprovação?"))).containsExactly(Topic.APROVACOES);
    }

    @Test
    void toleraUmErroDeDigitacao() {
        assertThat(a.topics(InternalAssistant.norm("quanto de despeza esse mes"))).containsExactly(Topic.DESPESAS);
        assertThat(a.topics(InternalAssistant.norm("como ta o estoqe"))).containsExactly(Topic.ESTOQUE);
        assertThat(a.topics(InternalAssistant.norm("faturamento"))).containsExactly(Topic.RESUMO);
        assertThat(a.topics(InternalAssistant.norm("faturamneto do mes"))).containsExactly(Topic.RESUMO);
        // palavra curta não vira outra ("compra" não é "comparar")
        assertThat(a.topics(InternalAssistant.norm("compra de mercadoria"))).doesNotContain(Topic.COMPARAR);
        assertThat(InternalAssistant.distance("despesa", "despeza")).isEqualTo(1);
    }

    @Test
    void periodosEscritos() {
        LocalDate today = LocalDate.of(2026, 12, 4);
        assertThat(p("vendas de hoje")).isEqualTo(new AiTools.Period(today, today.plusDays(1)));
        assertThat(p("vendas dos últimos 15 dias")).isEqualTo(new AiTools.Period(today.minusDays(14), today.plusDays(1)));
        assertThat(p("lucro dos ultimos tres meses").from()).isEqualTo(LocalDate.of(2026, 9, 5));
        assertThat(p("semana passada")).isEqualTo(new AiTools.Period(LocalDate.of(2026, 11, 23), LocalDate.of(2026, 11, 30)));
        assertThat(p("vendas do dia 15/11")).isEqualTo(new AiTools.Period(LocalDate.of(2026, 11, 15), LocalDate.of(2026, 11, 16)));
        assertThat(p("de 01/11/2026 a 15/11/2026")).isEqualTo(new AiTools.Period(LocalDate.of(2026, 11, 1), LocalDate.of(2026, 11, 16)));
        assertThat(p("resultado do ano passado")).isEqualTo(new AiTools.Period(LocalDate.of(2025, 1, 1), LocalDate.of(2026, 1, 1)));
        assertThat(p("trimestre passado")).isEqualTo(new AiTools.Period(LocalDate.of(2026, 7, 1), LocalDate.of(2026, 10, 1)));
        assertThat(p("outubro")).isEqualTo(new AiTools.Period(LocalDate.of(2026, 10, 1), LocalDate.of(2026, 11, 1)));
        assertThat(p("qual o lucro")).isNull();
        // a placa não vira data
        assertThat(p("caminhão ABC1D23")).isNull();
    }

    @Test
    void saudacaoAgradecimentoEContinuacao() {
        assertThat(InternalAssistant.isGreeting(InternalAssistant.norm("Bom dia, tudo bem?"))).isTrue();
        assertThat(InternalAssistant.isThanks(InternalAssistant.norm("valeu, obrigado!"))).isTrue();
        assertThat(InternalAssistant.isFollowUp(InternalAssistant.norm("e no mês passado?"))).isTrue();
        assertThat(InternalAssistant.isFollowUp(InternalAssistant.norm("qual foi o resultado de vendas da filial no mês"))).isFalse();
    }
}
