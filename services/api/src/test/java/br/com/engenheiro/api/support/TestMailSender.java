package br.com.engenheiro.api.support;

import jakarta.mail.Session;
import jakarta.mail.internet.MimeMessage;
import java.io.InputStream;
import java.util.List;
import java.util.Optional;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.springframework.mail.SimpleMailMessage;
import org.springframework.mail.javamail.JavaMailSender;

/** SMTP de teste: guarda as mensagens em memória (convites e códigos), para o teste ler como a pessoa leria. */
public class TestMailSender implements JavaMailSender {
    public static final List<SimpleMailMessage> SENT = new CopyOnWriteArrayList<>();

    /** Último código de 6 dígitos enviado para o endereço. */
    public static Optional<String> lastCode(String to) {
        for (int i = SENT.size() - 1; i >= 0; i--) {
            SimpleMailMessage m = SENT.get(i);
            if (m.getTo() != null && List.of(m.getTo()).contains(to) && m.getSubject().startsWith("Código")) {
                Matcher x = Pattern.compile("\\b(\\d{6})\\b").matcher(m.getText());
                if (x.find()) {
                    return Optional.of(x.group(1));
                }
            }
        }
        return Optional.empty();
    }

    @Override
    public void send(SimpleMailMessage... messages) {
        SENT.addAll(List.of(messages));
    }

    @Override
    public MimeMessage createMimeMessage() {
        return new MimeMessage((Session) null);
    }

    @Override
    public MimeMessage createMimeMessage(InputStream contentStream) {
        throw new UnsupportedOperationException();
    }

    @Override
    public void send(MimeMessage... mimeMessages) {
        throw new UnsupportedOperationException();
    }
}
