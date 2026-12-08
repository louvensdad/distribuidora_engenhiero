package br.com.engenheiro.api.catalogparties.products;

import java.util.List;

/** Medidas aceitas. Nenhuma equivalência universal: fator sempre por produto (cerebro/03, D01). */
public final class Units {
    /**
     * CANA_DOIS/TRES/QUATRO: as pilhas que o cliente chama de "cana de 2/3/4" (1 dúzia cortada em 2, 3 ou 4 pedaços;
     * ADR-045).
     */
    public static final List<String> ALL = List.of("UNIDADE", "DUZIA", "FEIXE", "MACO", "CAIXA", "SACO", "KG",
            "TONELADA", "CANA_DOIS", "CANA_TRES", "CANA_QUATRO");

    private static final java.util.Map<String, String[]> LABELS = java.util.Map.ofEntries(
            java.util.Map.entry("UNIDADE", new String[] {"unidade", "unidades"}),
            java.util.Map.entry("DUZIA", new String[] {"dúzia", "dúzias"}),
            java.util.Map.entry("FEIXE", new String[] {"feixe", "feixes"}),
            java.util.Map.entry("MACO", new String[] {"maço", "maços"}),
            java.util.Map.entry("CAIXA", new String[] {"caixa", "caixas"}),
            java.util.Map.entry("SACO", new String[] {"saco", "sacos"}),
            java.util.Map.entry("KG", new String[] {"kg", "kg"}),
            java.util.Map.entry("TONELADA", new String[] {"tonelada", "toneladas"}),
            java.util.Map.entry("CANA_DOIS", new String[] {"cana de 2", "canas de 2"}),
            java.util.Map.entry("CANA_TRES", new String[] {"cana de 3", "canas de 3"}),
            java.util.Map.entry("CANA_QUATRO", new String[] {"cana de 4", "canas de 4"}));

    private Units() {
    }

    /** "12,5 dúzias" — os mesmos rótulos das telas (singular só para exatamente 1). */
    public static String quantity(java.math.BigDecimal qty, String unit) {
        java.math.BigDecimal q = qty.stripTrailingZeros();
        String[] l = LABELS.getOrDefault(unit, new String[] {unit, unit});
        String n = (q.scale() < 0 ? q.setScale(0) : q).toPlainString().replace('.', ',');
        return n + " " + (q.abs().compareTo(java.math.BigDecimal.ONE) == 0 ? l[0] : l[1]);
    }

    /** Medidas só de venda: a cana chega bruta, por dúzia, e só vira pilha depois de limpa e cortada (ADR-045). */
    public static final java.util.Set<String> SALE_ONLY = java.util.Set.of("CANA_DOIS", "CANA_TRES", "CANA_QUATRO");

    /** "dúzias" — rótulo no plural, como nas telas. */
    public static String plural(String unit) {
        return LABELS.getOrDefault(unit, new String[] {unit, unit})[1];
    }

    public static boolean saleOnly(String unit) {
        return unit != null && SALE_ONLY.contains(unit);
    }

    public static boolean valid(String unit) {
        return unit != null && ALL.contains(unit);
    }
}
