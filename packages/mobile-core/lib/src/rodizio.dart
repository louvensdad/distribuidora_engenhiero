/// Rodízio municipal de São Paulo (ADR-049): final da placa proíbe circular num dia útil, das 7h às 10h e das 17h às
/// 20h. A empresa trabalha de dia, então o aviso destaca a manhã. Feriados não são tratados (o aviso aparece mesmo
/// assim; melhor avisar a mais do que a menos).
library;

/// Finais de placa por dia da semana (DateTime.monday = 1 … friday = 5).
const rodizioFinais = {
  DateTime.monday: {1, 2},
  DateTime.tuesday: {3, 4},
  DateTime.wednesday: {5, 6},
  DateTime.thursday: {7, 8},
  DateTime.friday: {9, 0},
};

const rodizioDias = {
  DateTime.monday: 'segunda',
  DateTime.tuesday: 'terça',
  DateTime.wednesday: 'quarta',
  DateTime.thursday: 'quinta',
  DateTime.friday: 'sexta',
};

/// Último algarismo da placa (ABC-1234 e Mercosul ABC1D23); null se não houver.
int? plateFinal(String plate) {
  final digits = plate.replaceAll(RegExp(r'[^0-9]'), '');
  return digits.isEmpty ? null : int.parse(digits[digits.length - 1]);
}

/// A placa está no rodízio na data (dia de São Paulo)?
bool inRodizio(String plate, DateTime day) {
  final f = plateFinal(plate);
  return f != null && (rodizioFinais[day.weekday]?.contains(f) ?? false);
}

/// Dia da semana do rodízio desta placa ("segunda" …), ou null.
String? rodizioDayOf(String plate) {
  final f = plateFinal(plate);
  if (f == null) return null;
  for (final e in rodizioFinais.entries) {
    if (e.value.contains(f)) return rodizioDias[e.key];
  }
  return null;
}

/// Texto do aviso para hoje.
String rodizioMessage(String plate) =>
    'Hoje é dia de rodízio da placa $plate (final ${plateFinal(plate)}): não circular no centro expandido de São Paulo '
    'das 7h às 10h (manhã) nem das 17h às 20h. Saia depois das 10h ou use outro carro.';
