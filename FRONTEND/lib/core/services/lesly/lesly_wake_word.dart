/// Recognising "Lesly" in speech-to-text output.
///
/// Speech recognisers spell the name many ways ("Leslie", "Lesley", "Lesli",
/// "Les Lee"), so all of them count. Whatever follows the name in the same
/// sentence is treated as the request, so "Lesly, book a ride" works in one go.
class LeslyWakeWord {
  LeslyWakeWord._();

  static final RegExp _pattern = RegExp(
    r"\b(?:(?:hey|hi|hello|oy|uy|hoy)[\s,]+)?(les+l(?:y|ey|ie|ee|i|e)|les+\s+(?:lee|li|ly|ley))\b[\s,.!?:]*",
    caseSensitive: false,
  );

  /// Null when the name was not said; otherwise the words after it (may be
  /// empty, meaning "Lesly" on its own: ask what they need).
  static String? requestAfterWakeWord(String transcript) {
    final match = _pattern.firstMatch(transcript);
    if (match == null) return null;
    return transcript.substring(match.end).trim();
  }

  static bool heard(String transcript) => requestAfterWakeWord(transcript) != null;
}

/// Short spoken confirmations, in English and Filipino.
class LeslyConfirmWords {
  LeslyConfirmWords._();

  static const _yes = [
    'yes', 'yeah', 'yep', 'sure', 'okay', 'ok', 'go ahead', 'do it', 'confirm',
    'oo', 'opo', 'sige', 'ge', 'tuloy', 'game', 'go',
  ];
  static const _no = [
    'no', 'nope', 'cancel that', 'stop', 'never mind', 'nevermind', "don't",
    'hindi', 'huwag', 'wag', 'ayoko', 'wag na', 'huwag na',
  ];

  static bool isYes(String text) => _matches(text, _yes) && !isNo(text);
  static bool isNo(String text) => _matches(text, _no);

  static bool _matches(String text, List<String> words) {
    final t = ' ${text.toLowerCase().replaceAll(RegExp(r"[^a-z' ]"), ' ')} ';
    return words.any((w) => t.contains(' $w '));
  }
}

/// "Book now" and its variants: the customer is done pinning and wants to
/// place the booking that is open on screen.
class LeslyBookNow {
  LeslyBookNow._();

  static final RegExp _pattern = RegExp(
    r"\b(book (it )?now|book (it|na)|place (the |my )?(order|booking)( now)?|i-?book (mo )?na|ibook (mo )?na|confirm (the )?booking|order (it )?now)\b",
    caseSensitive: false,
  );

  static bool matches(String text) => _pattern.hasMatch(text);
}
