package br.com.engenheiro.api.team;

import org.springframework.beans.factory.ObjectProvider;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.mail.SimpleMailMessage;
import org.springframework.mail.javamail.JavaMailSender;
import org.springframework.stereotype.Component;

/** Transporte opcional. A URL só existe em memória e nunca é escrita em logs ou auditoria. */
@Component
public class TeamInviteEmailSender {
    private final ObjectProvider<JavaMailSender> sender;
    private final String host;
    private final String from;

    public TeamInviteEmailSender(ObjectProvider<JavaMailSender> sender,
                                 @Value("${spring.mail.host:}") String host,
                                 @Value("${engenheiro.mail.from:}") String from) {
        this.sender = sender;
        this.host = host;
        this.from = from;
    }

    public boolean configured() {
        return !host.isBlank() && !from.isBlank() && sender.getIfAvailable() != null;
    }

    public void send(String recipient, String name, String company, String link) {
        JavaMailSender mail = sender.getIfAvailable();
        if (!configured() || mail == null) throw new IllegalStateException("SMTP indisponível");
        SimpleMailMessage message = new SimpleMailMessage();
        message.setFrom(from);
        message.setTo(recipient);
        message.setSubject("Convite de primeiro acesso — " + company);
        message.setText("Olá " + name + ",\n\n" + company + " convidou você para configurar seu acesso.\n"
                + "Conclua seu primeiro acesso pelo link individual (válido por 7 dias):\n\n" + link
                + "\n\nSe você não esperava este convite, ignore esta mensagem.");
        mail.send(message);
    }

    /** Código de verificação do primeiro acesso (válido por 15 minutos). Nunca é registrado em log ou auditoria. */
    public void sendCode(String recipient, String name, String company, String code) {
        JavaMailSender mail = sender.getIfAvailable();
        if (!configured() || mail == null) throw new IllegalStateException("SMTP indisponível");
        SimpleMailMessage message = new SimpleMailMessage();
        message.setFrom(from);
        message.setTo(recipient);
        message.setSubject("Código de verificação — " + company);
        message.setText("Olá " + name + ",\n\nSeu código para confirmar este e-mail no primeiro acesso à " + company
                + " é:\n\n    " + code + "\n\nEle vale por 15 minutos. Se você não pediu, ignore esta mensagem.");
        mail.send(message);
    }
}
