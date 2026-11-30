package br.com.engenheiro.api.team;

import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.util.Locale;
import java.util.regex.Pattern;

/**
 * Token do link de convite (ADR-039). Desde 30/11/2026 só letras minúsculas e dígitos (base32, 52 caracteres): sem
 * "-" nem "_", que aplicativos de mensagem, detectores de link e a seleção de texto do celular cortam ou alteram — o
 * link chegava ao servidor diferente do emitido e a página dizia "Convite indisponível". Links já emitidos no formato
 * anterior (base64url, 43) continuam valendo até vencer. A limpeza tira só o que nunca faz parte de um token (espaços,
 * caracteres invisíveis, pontuação colada no fim, codificação %XX); um token alterado de verdade continua recusado.
 */
final class InviteTokens {
    private static final char[] ALPHABET = "abcdefghijklmnopqrstuvwxyz234567".toCharArray();
    private static final Pattern CURRENT = Pattern.compile("[a-z2-7]{52}");
    private static final Pattern LEGACY = Pattern.compile("[A-Za-z0-9_-]{43}");

    private InviteTokens() {
    }

    static String encode(byte[] bytes) {
        StringBuilder out = new StringBuilder((bytes.length * 8 + 4) / 5);
        int buffer = 0;
        int bits = 0;
        for (byte b : bytes) {
            buffer = (buffer << 8) | (b & 0xff);
            bits += 8;
            while (bits >= 5) {
                out.append(ALPHABET[(buffer >> (bits - 5)) & 31]);
                bits -= 5;
            }
        }
        if (bits > 0) {
            out.append(ALPHABET[(buffer << (5 - bits)) & 31]);
        }
        return out.toString();
    }

    /** Forma canônica do que chegou do navegador, ou null se não for um token possível. */
    static String canonical(String raw) {
        if (raw == null) {
            return null;
        }
        String t = raw;
        if (t.contains("%")) {
            try {
                t = URLDecoder.decode(t.replace("+", "%2B"), StandardCharsets.UTF_8);
            } catch (IllegalArgumentException e) {
                return null;
            }
        }
        t = t.replaceAll("[\\s\\u200B-\\u200D\\u2060\\uFEFF]", "");
        if (t.startsWith("#")) {
            t = t.substring(1);
        }
        t = t.replaceAll("[.,;:!?)\\]}>\"'»”’]+$", "");
        String lower = t.toLowerCase(Locale.ROOT);
        if (CURRENT.matcher(lower).matches()) {
            return lower;
        }
        return LEGACY.matcher(t).matches() ? t : null;
    }

    /** Para o log de diagnóstico: formato do que chegou, sem nenhum caractere do token. */
    static String shape(String raw) {
        if (raw == null || raw.isEmpty()) {
            return "vazio";
        }
        String c = canonical(raw);
        return (c == null ? "invalido" : c.length() == 52 ? "atual" : "anterior") + "/" + raw.length();
    }
}
