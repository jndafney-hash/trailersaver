/// Minimal parser for Valve's KeyValues text format (.vdf / .acf):
/// `"key" "value"` pairs and `"key" { ... }` blocks. Returns nested maps of
/// strings. Unquoted tokens, comments and `\\` escapes are handled; anything
/// unparseable yields what was read so far rather than throwing.
abstract final class Vdf {
  static Map<String, Object> parse(String text) {
    final tokens = _tokenize(text);
    var i = 0;
    Map<String, Object> block() {
      final map = <String, Object>{};
      while (i < tokens.length) {
        final t = tokens[i++];
        if (t == '}') return map;
        if (t == '{') continue; // stray brace
        if (i >= tokens.length) break;
        final next = tokens[i];
        if (next == '{') {
          i++;
          map[t] = block();
        } else if (next != '}') {
          i++;
          map[t] = next;
        }
      }
      return map;
    }

    return block();
  }

  static List<String> _tokenize(String s) {
    final out = <String>[];
    var i = 0;
    while (i < s.length) {
      final c = s[i];
      if (c == '"') {
        final buf = StringBuffer();
        i++;
        while (i < s.length && s[i] != '"') {
          if (s[i] == '\\' && i + 1 < s.length) {
            final n = s[i + 1];
            buf.write(switch (n) {
              'n' => '\n',
              't' => '\t',
              _ => n,
            });
            i += 2;
          } else {
            buf.write(s[i++]);
          }
        }
        i++;
        out.add(buf.toString());
      } else if (c == '{' || c == '}') {
        out.add(c);
        i++;
      } else if (c == '/' && i + 1 < s.length && s[i + 1] == '/') {
        while (i < s.length && s[i] != '\n') {
          i++;
        }
      } else if (c.trim().isEmpty) {
        i++;
      } else {
        final start = i;
        while (i < s.length && !'"{} \t\r\n'.contains(s[i])) {
          i++;
        }
        out.add(s.substring(start, i));
      }
    }
    return out;
  }
}
