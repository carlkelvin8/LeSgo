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

/// Lower case, curly apostrophes straightened, punctuation and hyphens as spaces.
String _spoken(String text) => text
    .toLowerCase()
    .replaceAll('’', "'")
    .replaceAll(RegExp(r"[^a-z0-9ñ' ]"), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Short spoken confirmations, in English and Filipino.
///
/// A "yes" runs things like cancelling an order, so it has to be the whole
/// answer: an agreeing word, plus nothing but politeness or the action itself.
/// "Not sure", "okay wait" or "go back" are never a yes.
class LeslyConfirmWords {
  LeslyConfirmWords._();

  static final RegExp _yes = RegExp(
    r'\b(yes|yeah|yep|sure|okay|ok|go ahead|do it|confirm|oo|opo|sige|ge|ituloy|tuloy|game|go)\b',
  );

  /// Words that may come with a yes without changing its meaning.
  static const _fillers = {
    'please', 'po', 'na', 'nga', 'lang', 'naman', 'it', 'that', 'yan', 'mo',
    'ko', 'i', 'lesly', 'thanks', 'thank', 'you', 'cancel', 'book', 'send',
    'order', 'proceed',
  };

  static final RegExp _no = RegExp(
    r"\b(no|nope|not|cancel that|stop|never mind|nevermind|don't|dont|wait|later|hindi|huwag|wag|ayoko|teka|mamaya)\b",
  );

  static bool isYes(String text) {
    final t = _spoken(text);
    if (isNo(t) || !_yes.hasMatch(t)) return false;
    return t
        .replaceAll(_yes, ' ')
        .split(' ')
        .every((word) => word.isEmpty || _fillers.contains(word));
  }

  static bool isNo(String text) => _no.hasMatch(_spoken(text));
}

/// "Book now" and its variants: the customer is done pinning and wants to
/// place the booking that is open on screen.
class LeslyBookNow {
  LeslyBookNow._();

  static final RegExp _pattern = RegExp(
    r"\b(book (it )?now|book (it|na)|place (the |my )?(order|booking)( now)?|i ?book (mo )?na|confirm (the )?booking|order (it )?now)\b",
  );

  /// Refusals and "not yet": negations, or a time other than now.
  static final RegExp _heldBack = RegExp(
    r"\b(no|not|don't|dont|can't|cant|cannot|never|wait|later|tomorrow|tonight|next|hindi|huwag|wag|ayoko|teka|mamaya|bukas)\b",
  );

  /// Asking about booking rather than asking for it.
  static final RegExp _question = RegExp(
    r'\b(should (i|we)|can i|may i|do i|how|what|when|why|paano|pano|bakit|kailan)\b',
  );

  /// The words are about pressing Book, whatever the customer means by them.
  static bool mentions(String text) => _pattern.hasMatch(_spoken(text));

  /// A clear instruction to book right now. This books without a second tap.
  static bool matches(String text) {
    final t = _spoken(text);
    return _pattern.hasMatch(t) &&
        !_heldBack.hasMatch(t) &&
        !_question.hasMatch(t);
  }
}

/// Tells a request to cancel apart from talk about cancelling.
class LeslyCancel {
  LeslyCancel._();

  static final RegExp _mentioned = RegExp(r'cancel|kansel|kansela');

  /// "cancel", "pa cancel", "i cancel", "ikansela" - not "cancelled".
  static final RegExp _verb = RegExp(
    r'\b(cancel|(pa|i)? ?kansel(a|in)?|(pa|i)cancel|ikansela)\b',
  );

  static final RegExp _refused = RegExp(
    r"\b(don't|dont|do not|never|huwag|wag)( \w+){0,2}? (i |pa )?(i|pa)?(cancel|kansel)",
  );

  /// Questions, and reports of something that already happened.
  static final RegExp _about = RegExp(
    r'\b(why|bakit|how|paano|pano|what|when|kailan|is there|was|did|if i|na ?cancel|nacancel)\b',
  );

  static bool mentions(String text) => _mentioned.hasMatch(_spoken(text));

  static bool refused(String text) => _refused.hasMatch(_spoken(text));

  static bool requested(String text) {
    final t = _spoken(text);
    return _verb.hasMatch(t) && !_refused.hasMatch(t) && !_about.hasMatch(t);
  }
}
