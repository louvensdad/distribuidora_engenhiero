package br.com.engenheiro.api.chat;

import br.com.engenheiro.api.chat.ChatService.Contact;
import br.com.engenheiro.api.chat.ChatService.MessageView;
import br.com.engenheiro.api.chat.ChatService.SendCommand;
import br.com.engenheiro.api.chat.ChatService.Summary;
import br.com.engenheiro.api.identityaccess.domain.Actor;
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
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

/** Chat interno patrão ↔ equipe (ADR-051). Qualquer pessoa ativa usa; quem fala com quem é decidido no servidor. */
@RestController
@RequestMapping("/api/v1/chat")
public class ChatController {
    private final ChatService service;

    public ChatController(ChatService service) {
        this.service = service;
    }

    @GetMapping("/contacts")
    public ResponseEntity<Map<String, List<Contact>>> contacts(Actor actor) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(Map.of("items", service.contacts(actor)));
    }

    @GetMapping("/summary")
    public ResponseEntity<Summary> summary(Actor actor) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.summary(actor));
    }

    @GetMapping("/messages")
    public ResponseEntity<Map<String, List<MessageView>>> thread(Actor actor, @RequestParam UUID with,
                                                                 @RequestParam(defaultValue = "100") int limit) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(Map.of("items", service.thread(actor, with, limit)));
    }

    @PostMapping("/messages")
    public ResponseEntity<MessageView> send(Actor actor, @RequestBody SendCommand body) {
        return ResponseEntity.status(HttpStatus.CREATED).body(service.send(actor, body));
    }

    @PostMapping("/messages/{id}/acknowledgement")
    public ResponseEntity<MessageView> acknowledge(Actor actor, @PathVariable UUID id) {
        return ResponseEntity.ok(service.acknowledge(actor, id));
    }
}
