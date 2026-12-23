import 'package:flutter_test/flutter_test.dart';
import 'package:trailersaver/services/command_line.dart';

void main() {
  test('splits like CommandLineToArgvW', () {
    expect(splitWindowsArgs(r'-L "C:\a b\core.dll" "D:\ROMs\x (USA).sfc"'), [
      '-L',
      r'C:\a b\core.dll',
      r'D:\ROMs\x (USA).sfc',
    ]);
    expect(splitWindowsArgs(r'--fullscreen   -g "C:\Games\"'), [
      '--fullscreen',
      '-g',
      r'C:\Games"',
    ]);
    expect(splitWindowsArgs(r'a\\\"b c'), [r'a\"b', 'c']);
    expect(splitWindowsArgs('""'), ['']);
    expect(splitWindowsArgs('  '), isEmpty);
  });
}
