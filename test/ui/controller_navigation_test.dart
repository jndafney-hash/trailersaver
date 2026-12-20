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
    await tester.pumpWidget(
      MaterialApp(
        home: ControllerNavigation(
          commands: pad.stream,
          onStart: () => started = true,
          child: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Column(
                children: [
                  FilledButton(
                    autofocus: true,
                    onPressed: () => pressed.add('one'),
                    child: const Text('One'),
                  ),
                  SwitchListTile(
                    title: const Text('Two'),
                    value: switchOn,
                    onChanged: (v) => setState(() => switchOn = v),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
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

  testWidgets('down walks a long page to the very bottom, then wraps', (tester) async {
    final pad = StreamController<MenuCommand>();
    final controller = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        home: ControllerNavigation(
          commands: pad.stream,
          child: Scaffold(
            body: SingleChildScrollView(
              controller: controller,
              child: Column(
                children: [
                  for (var i = 0; i < 30; i++)
                    // Side by side and of different sizes: searching by
                    // position used to skip or stop here.
                    Row(
                      children: [
                        TextButton(onPressed: () {}, child: Text('Item $i')),
                        if (i.isEven)
                          SizedBox(
                            height: 80,
                            child: TextButton(onPressed: () {}, child: Text('Wide $i')),
                          ),
                      ],
                    ),
                  const SizedBox(height: 600, child: Text('Text at the bottom')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    String focused() {
      String? text;
      void visit(Element e) {
        if (text != null) return;
        final w = e.widget;
        if (w is Text) {
          text = w.data;
        } else {
          e.visitChildren(visit);
        }
      }

      visit(FocusManager.instance.primaryFocus!.context! as Element);
      return text!;
    }

    for (var i = 0; i < 44; i++) {
      pad.add(MenuCommand.down);
      await tester.pumpAndSettle();
    }
    expect(focused(), 'Wide 28');
    pad.add(MenuCommand.down);
    await tester.pumpAndSettle();
    expect(focused(), 'Item 29');
    // At the last item: down scrolls the rest into view first...
    pad.add(MenuCommand.down);
    await tester.pumpAndSettle();
    expect(focused(), 'Item 29');
    while (controller.offset < controller.position.maxScrollExtent) {
      pad.add(MenuCommand.down);
      await tester.pumpAndSettle();
    }
    // ...then goes back to the top.
    pad.add(MenuCommand.down);
    await tester.pumpAndSettle();
    expect(focused(), 'Item 0');
    await pad.close();
  });

  testWidgets('LB / RB jump between section headers', (tester) async {
    final pad = StreamController<MenuCommand>();
    final headers = [for (var i = 0; i < 3; i++) FocusNode()];
    MenuSections.headers.addAll(headers);
    addTearDown(() => MenuSections.headers.removeAll(headers));
    await tester.pumpWidget(
      MaterialApp(
        home: ControllerNavigation(
          commands: pad.stream,
          child: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  for (var i = 0; i < 3; i++) ...[
                    ListTile(focusNode: headers[i], title: Text('Section $i'), onTap: () {}),
                    for (var j = 0; j < 8; j++) TextButton(onPressed: () {}, child: Text('$i.$j')),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    pad.add(MenuCommand.nextSection);
    await tester.pumpAndSettle();
    expect(headers[0].hasPrimaryFocus, isTrue);
    pad.add(MenuCommand.nextSection);
    await tester.pumpAndSettle();
    pad.add(MenuCommand.nextSection);
    await tester.pumpAndSettle();
    expect(headers[2].hasPrimaryFocus, isTrue);
    pad.add(MenuCommand.previousSection);
    await tester.pumpAndSettle();
    expect(headers[1].hasPrimaryFocus, isTrue);
    await pad.close();
  });
}
