/// Which language the customer is using, and whether they are asking how
/// something works rather than asking Lesly to do it. Runs on the device.
class LeslyLanguage {
  LeslyLanguage._();

  /// Words that do not appear in an English request. "pa-cancel" and
  /// "mag-book" split into their prefix and the English word.
  static const _markers = {
    'ako',
    'ang',
    'asan',
    'ba',
    'bakit',
    'gusto',
    'ikansela',
    'kailan',
    'kamusta',
    'kansel',
    'ko',
    'kong',
    'kumusta',
    'mag',
    'magandang',
    'magkano',
    'meron',
    'mga',
    'mo',
    'naman',
    'nasaan',
    'nasan',
    'ng',
    'pa',
    'padala',
    'paano',
    'paki',
    'pamasahe',
    'pano',
    'papaano',
    'po',
    'puwede',
    'pwede',
    'saan',
    'salamat',
    'sige',
    'ulit',
    'ulitin',
    'umorder',
    'wala',
    'yung',
  };

  static bool isFilipino(String text) =>
      text.toLowerCase().split(RegExp(r'[^a-zñ]+')).any(_markers.contains);

  static final RegExp _howTo = RegExp(
    r'\b(how (do|to|can|does)|what happens|paano|pano|papaano)\b',
    caseSensitive: false,
  );

  static bool isHowTo(String text) => _howTo.hasMatch(text);
}
