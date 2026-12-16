import 'package:flutter_test/flutter_test.dart';
import 'package:trailersaver/services/idle_rules.dart';

void main() {
  test('stick drift is not activity, a button press is', () {
    const rest = PadState(0, 0, 0, [100, -200, 0, 0]);
    expect(const PadState(0, 5, 0, [1500, -900, 300, 0]).differsFrom(rest), isFalse);
    expect(const PadState(0x1000, 0, 0, [100, -200, 0, 0]).differsFrom(rest), isTrue);
    expect(const PadState(0, 0, 0, [20000, -200, 0, 0]).differsFrom(rest), isTrue);
  });

  test('launchers count, games do not', () {
    expect(isLauncher('Winhanced.exe'), isTrue);
    expect(isLauncher('XboxPcApp.exe'), isTrue);
    expect(isLauncher(null), isTrue);
    expect(isLauncher('eldenring.exe'), isFalse);
    expect(isLauncher('?'), isFalse);
    expect(
      isLauncher(
        r'C:\Program Files\WindowsApps\Microsoft.GamingApp_2512.1.0_x64__8wekyb3d8bbwe\XboxPcAppFT.exe',
      ),
      isTrue,
    );
    expect(isLauncher(r'C:\XboxGames\Forza Horizon 5\Content\ForzaHorizon5.exe'), isFalse);
    expect(isLauncher(r'C:\Users\me\AppData\Local\Programs\Winhanced\Winhanced.exe'), isTrue);
    expect(isLauncher(r'C:\Games\Elden Ring\eldenring.exe'), isFalse);
  });

  test('starts once per idle period, only with a launcher in front', () {
    final t = IdleTrigger();
    const after = Duration(minutes: 5);
    bool check(int min, {bool launcher = true}) => t.check(
      idle: Duration(minutes: min),
      after: after,
      launcherInFront: launcher,
    );
    expect(check(4), isFalse);
    expect(check(6, launcher: false), isFalse); // a game is open
    expect(check(6), isTrue);
    expect(check(7), isFalse); // already started this time
    expect(check(0), isFalse); // someone used the PC
    expect(check(5), isTrue);
  });
}
