const _accents = {
  'a': 'áäàâãåą',
  'c': 'čćç',
  'd': 'ďđ',
  'e': 'éěëèêę',
  'i': 'íïìî',
  'l': 'ľĺł',
  'n': 'ňńñ',
  'o': 'óöòôõőø',
  'r': 'řŕ',
  's': 'šśş',
  't': 'ťţ',
  'u': 'úůüùûű',
  'y': 'ýÿ',
  'z': 'žźż',
};

final _fold = {
  for (final entry in _accents.entries)
    for (final char in entry.value.split('')) char: entry.key,
};

String foldHobName(String name) => foldAccents(name.trim());

String foldAccents(String text) =>
    text.toLowerCase().split('').map((char) => _fold[char] ?? char).join();
