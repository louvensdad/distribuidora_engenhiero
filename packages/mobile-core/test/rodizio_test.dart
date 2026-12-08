import 'package:engenheiro_core/src/rodizio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('final da placa decide o dia (rodízio de São Paulo)', () {
    final terca = DateTime(2026, 12, 8); // terça
    expect(terca.weekday, DateTime.tuesday);
    expect(inRodizio('ABC-1234', terca), isTrue);   // final 4
    expect(inRodizio('ABC1D23', terca), isTrue);    // Mercosul, final 3
    expect(inRodizio('ABC-1235', terca), isFalse);
    expect(inRodizio('ABC-1230', DateTime(2026, 12, 11)), isTrue); // sexta, final 0
    expect(inRodizio('ABC-1234', DateTime(2026, 12, 12)), isFalse); // sábado não tem rodízio
    expect(rodizioDayOf('XYZ-9871'), 'segunda');
    expect(plateFinal('sem número'), isNull);
  });
}
