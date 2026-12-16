import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trailersaver/services/menu_input.dart';
import 'package:trailersaver/ui/controller_navigation.dart';

void main() {
  testWidgets('D-pad moves between items, A presses, Start starts', (tester) async {
    final pad = StreamController<MenuCommand>();
    final pressed = <String>[];
    var switchOn = false;
    var started = false;
    await tester.pumpWidget(MaterialApp(
      home: ControllerNavigation(
        commands: pad.stream,
        onStart: () => started = true,
        child: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Column(children: [
              FilledButton(
                  autofocus: true, onPressed: () => pressed.add('one'), child: const Text('One')),
              SwitchListTile(
                  title: const Text('Two'),
                  value: switchOn,
                  onChanged: (v) => setState(() => switchOn = v)),
            ]),
          ),
        ),
      ),
    ));
    await tester.pump();

    pad.add(MenuCommand.activate);
    await tester.pump();
    expect(pressed, ['one']);

    pad.add(MenuCommand.down);
    await tester.pump();
    pad.add(MenuCommand.activate);
    await tester.pump();
    expect(switchOn, isTrue);
    expect(pressed, ['one']);

    pad.add(MenuCommand.start);
    await tester.pump();
    expect(started, isTrue);
    await pad.close();
  });
}
