package br.com.engenheiro.api.catalogparties.products;

import java.util.List;

/** Medidas aceitas. Nenhuma equivalência universal: fator sempre por produto (cerebro/03, D01). */
public final class Units {
    public static final List<String> ALL = List.of("UNIDADE", "DUZIA", "FEIXE", "MACO", "CAIXA", "SACO", "KG",
            "TONELADA");

    private static final java.util.Map<String, String[]> LABELS = java.util.Map.of(
            "UNIDADE", new String[] {"unidade", "unidades"}, "DUZIA", new String[] {"dúzia", "dúzias"},
            "FEIXE", new String[] {"feixe", "feixes"}, "MACO", new String[] {"maço", "maços"},
            "CAIXA", new String[] {"caixa", "caixas"}, "SACO", new String[] {"saco", "sacos"},
            "KG", new String[] {"kg", "kg"}, "TONELADA", new String[] {"tonelada", "toneladas"});

    private Units() {
    }

    /** "12,5 dúzias" — os mesmos rótulos das telas (singular só para exatamente 1). */
    public static String quantity(java.math.BigDecimal qty, String unit) {
        java.math.BigDecimal q = qty.stripTrailingZeros();
        String[] l = LABELS.getOrDefault(unit, new String[] {unit, unit});
        String n = (q.scale() < 0 ? q.setScale(0) : q).toPlainString().replace('.', ',');
        return n + " " + (q.abs().compareTo(java.math.BigDecimal.ONE) == 0 ? l[0] : l[1]);
    }

    public static boolean valid(String unit) {
        return unit != null && ALL.contains(unit);
    }
}
