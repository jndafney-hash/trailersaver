/// Splits a Windows command line into arguments, following the rules of
/// `CommandLineToArgvW`: whitespace separates arguments, double quotes group
/// them, `\"` is a literal quote, and backslashes are literal otherwise
/// (so `"C:\Games\My Game\"` style paths survive).
List<String> splitWindowsArgs(String commandLine) {
  final args = <String>[];
  final current = StringBuffer();
  var inQuotes = false;
  var hasToken = false;
  var i = 0;
  while (i < commandLine.length) {
    final c = commandLine[i];
    if (c == r'\') {
      var slashes = 0;
      while (i < commandLine.length && commandLine[i] == r'\') {
        slashes++;
        i++;
      }
      if (i < commandLine.length && commandLine[i] == '"') {
        current.write(r'\' * (slashes ~/ 2));
        if (slashes.isOdd) {
          current.write('"');
          i++;
        }
      } else {
        current.write(r'\' * slashes);
      }
      hasToken = true;
      continue;
    }
    if (c == '"') {
      // "" inside quotes is a literal quote.
      if (inQuotes && i + 1 < commandLine.length && commandLine[i + 1] == '"') {
        current.write('"');
        i += 2;
        continue;
      }
      inQuotes = !inQuotes;
      hasToken = true;
      i++;
      continue;
    }
    if ((c == ' ' || c == '\t') && !inQuotes) {
      if (hasToken) {
        args.add(current.toString());
        current.clear();
        hasToken = false;
      }
      i++;
      continue;
    }
    current.write(c);
    hasToken = true;
    i++;
  }
  if (hasToken) args.add(current.toString());
  return args;
}
