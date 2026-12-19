// GM: avsnittets sändningsdatum, "sändes 11 juli 2025".
//
// Datumet är avsnittets PremiereDate hos servern. Moonfin GM har bara svenska
// än, så texten och månadsnamnen står här och inte i appens språkfiler.

const _months = [
  'januari',
  'februari',
  'mars',
  'april',
  'maj',
  'juni',
  'juli',
  'augusti',
  'september',
  'oktober',
  'november',
  'december',
];

/// "sändes 11 juli 2025" för ett avsnitt som har sänts. Null utan datum och för
/// ett datum som inte har varit än, så att ingenting visas då.
///
/// Servern anger dagen som midnatt i UTC, så dagen läses i UTC: annars hamnar
/// den en dag fel väster om Greenwich.
String? gmAired(DateTime? date, {DateTime? now}) {
  if (date == null) return null;
  final day = date.toUtc();
  if (day.year < 1900) return null;
  final today = (now ?? DateTime.now()).toUtc();
  if (DateTime.utc(
    day.year,
    day.month,
    day.day,
  ).isAfter(DateTime.utc(today.year, today.month, today.day))) {
    return null;
  }
  return 'sändes ${day.day} ${_months[day.month - 1]} ${day.year}';
}

/// Samma sak ur serverns råa värde ("2025-07-11T00:00:00.0000000Z"), för
/// spelarens köposter som inte är hela objekt.
String? gmAiredRaw(Object? raw, {DateTime? now}) =>
    raw is String ? gmAired(DateTime.tryParse(raw), now: now) : null;

/// Avsnittets rad i spelaren med datumet sist: "S1:E1 - Namnet · sändes 11 juli 2025".
String gmWithAired(String line, String? aired) =>
    aired == null || line.isEmpty ? line : '$line · $aired';
