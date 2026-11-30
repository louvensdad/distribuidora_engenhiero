import 'package:engenheiro_core/engenheiro_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'app_test.dart' show j;
import 'patrao_test.dart' show loginOwner;

void main() {
  testWidgets(
    'App Patrão mostra aprovação pendente e envia decisão ao endpoint administrativo',
    (tester) async {
      final requests = <String>[];
      await loginOwner(
        tester,
        (_) => const TeamInvitesScreen(),
        const ['users.view'],
        (http.Request request) async {
          requests.add('${request.method} ${request.url.path}');
          if (request.url.path == '/api/v1/team/invites')
            return j(200, {
              'items': [
                {
                  'id': 'invite-1',
                  'display_name': 'Joana Patrão',
                  'email': 'joana@example.com',
                  'role_template': 'ADMIN',
                  'clients': ['engenheiro-web', 'engenheiro-gestao'],
                  'account_status': 'AWAITING_APPROVAL',
                  'invite_status': 'COMPLETED',
                  'expires_at': '2026-12-07T12:00:00Z',
                  'link': null,
                },
              ],
            });
          if (request.url.path == '/api/v1/team/invites/invite-1/approve')
            return j(204, {});
          return j(404, {});
        },
      );

      expect(find.text('Convites e pré-cadastros'), findsOneWidget);
      expect(find.text('Joana Patrão'), findsOneWidget);
      expect(find.textContaining('Aguardando aprovação'), findsOneWidget);
      await tester.tap(find.text('Aprovar acesso'));
      await tester.pumpAndSettle();
      expect(find.text('Aprovar primeiro acesso?'), findsOneWidget);
      await tester.tap(find.text('Aprovar').last);
      await tester.pumpAndSettle();
      expect(requests, contains('POST /api/v1/team/invites/invite-1/approve'));
    },
  );
}
