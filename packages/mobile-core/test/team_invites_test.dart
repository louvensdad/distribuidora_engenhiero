import 'dart:convert';

import 'package:engenheiro_core/engenheiro_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'app_test.dart' show j;
import 'patrao_test.dart' show loginOwner;

Map<String, dynamic> _invite([Map<String, dynamic> over = const {}]) => {
      'id': 'invite-1', 'display_name': 'Joana Patrão', 'email': null, 'phone': null, 'role_template': 'ADMIN',
      'custom': false, 'clients': ['engenheiro-gestao', 'engenheiro-web'], 'branch_id': 'b1', 'branch_name': 'Matriz',
      'access_version': 4, 'account_status': 'AWAITING_APPROVAL', 'invite_status': 'COMPLETED',
      'status_label': 'Aguardando aprovação', 'expires_at': null, 'approval_required': true, 'link': null, ...over,
    };

Map<String, dynamic> _detail(Map<String, dynamic> invite) => {
      'invite': invite, 'grants': [], 'confirmed_name': 'Joana Souza', 'confirmed_email': 'joana@ex.com',
      'confirmed_phone': null, 'email_verified': true,
      'history': [{'at': '2026-11-30T12:00:00Z', 'action': 'first_access.completed', 'actor_name': 'Joana Souza', 'details': {}}],
    };

void main() {
  testWidgets('App Patrão: lista com a situação do servidor; aprovação envia a versão conferida (ADR-039)', (tester) async {
    final requests = <String>[];
    String? approveBody;
    await loginOwner(tester, (_) => const TeamInvitesScreen(), const ['users.view'], (http.Request r) async {
      requests.add('${r.method} ${r.url.path}');
      if (r.url.path == '/api/v1/team/invites') return j(200, [_invite()]);
      if (r.url.path == '/api/v1/team/invites/invite-1' && r.method == 'GET') return j(200, _detail(_invite()));
      if (r.url.path == '/api/v1/team/invites/invite-1/approve') {
        approveBody = r.body;
        return j(200, _invite({'account_status': 'ACTIVE', 'status_label': 'Ativo'}));
      }
      return j(404, {});
    });
    expect(find.text('Joana Patrão'), findsOneWidget);
    expect(find.textContaining('Aguardando aprovação'), findsOneWidget);
    await tester.tap(find.text('Joana Patrão'));
    await tester.pumpAndSettle();
    expect(find.textContaining('acesso completo à empresa'), findsWidgets);
    await tester.scrollUntilVisible(find.textContaining('Concluiu primeiro acesso'), 200, scrollable: find.byType(Scrollable).last);
    expect(find.textContaining('Concluiu primeiro acesso'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Aprovar e ativar'), -200, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('Aprovar e ativar'));
    await tester.pumpAndSettle();
    expect(requests, contains('POST /api/v1/team/invites/invite-1/approve'));
    expect(jsonDecode(approveBody!), {'access_version': 4});
  });

  testWidgets('App Patrão: quando a API pede entrada recente, oferece "Entrar de novo"', (tester) async {
    var called = false;
    await loginOwner(tester, (_) => const TeamInviteDetailScreen(id: 'invite-1'), const ['users.view'], (http.Request r) async {
      if (r.url.path == '/api/v1/team/invites/invite-1' && r.method == 'GET') return j(200, _detail(_invite()));
      if (r.url.path == '/api/v1/team/invites/invite-1/approve') {
        called = true;
        return j(403, {'status': 403, 'code': 'FORBIDDEN', 'detail': 'Confirme sua identidade',
          'errors': [{'field': 'reauth', 'message': 'x'}]});
      }
      return j(404, {});
    });
    await tester.scrollUntilVisible(find.textContaining('Concluiu primeiro acesso'), 200, scrollable: find.byType(Scrollable).last);
    await tester.scrollUntilVisible(find.text('Aprovar e ativar'), -100, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aprovar e ativar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    expect(called, isTrue);
    expect(find.text('Entrar de novo'), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);
  });
}
