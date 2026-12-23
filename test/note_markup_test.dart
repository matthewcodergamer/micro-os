import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/core/note_markup.dart';

const _note = '# Shopping\n\nFor **Sunday** and `rent.txt`\n- milk\n- [ ] eggs\n  - [x] bread\nplain - not a list\n**open';

TextEditingValue _typed(String text, int at) =>
    TextEditingValue(text: text, selection: TextSelection.collapsed(offset: at));

void main() {
  testWidgets('what is drawn is as long as the text, so the cursor stays right', (tester) async {
    final controller = NoteEditingController(text: _note, accent: Colors.yellow);
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(home: Material(child: TextField(controller: controller, maxLines: null))));
    final span = controller.buildTextSpan(
      context: tester.element(find.byType(TextField)),
      style: const TextStyle(fontSize: 16),
      withComposing: false,
    );
    final drawn = span.toPlainText();
    expect(drawn.length, _note.length);
    // Every ordinary character is still the one that was typed.
    for (var i = 0; i < drawn.length; i++) {
      if (drawn[i] != _note[i]) expect('-[ ', contains(_note[i]), reason: 'at $i');
    }
    expect(controller.text, _note);
  });

  test('a tap checks a box and a second tap clears it', () {
    final controller = NoteEditingController(text: _note, accent: Colors.yellow);
    addTearDown(controller.dispose);
    final eggs = _note.indexOf('- [ ] eggs');
    expect(controller.toggleBoxAt(eggs + 1), isTrue);
    expect(controller.text, contains('- [x] eggs'));
    expect(controller.toggleBoxAt(eggs), isTrue);
    expect(controller.text, _note);
    // In the words, a tap only moves the cursor.
    expect(controller.toggleBoxAt(eggs + 9), isFalse);
    expect(controller.toggleBoxAt(_note.indexOf('milk')), isFalse);
  });

  test('the checklist button makes a line a checkbox and back', () {
    final controller = NoteEditingController(text: 'eggs', accent: Colors.yellow);
    addTearDown(controller.dispose);
    controller.selection = const TextSelection.collapsed(offset: 4);
    controller.toggleChecklist();
    expect(controller.value, _typed('- [ ] eggs', 10));
    controller.toggleChecklist();
    expect(controller.value, _typed('eggs', 4));
    // A title is left alone: the list starts under it.
    controller.value = _typed('# Trip', 6);
    controller.toggleChecklist();
    expect(controller.value, _typed('# Trip\n- [ ] ', 13));
  });

  test('Return continues a list, and ends it on an empty item', () {
    final format = NoteListFormatter();
    TextEditingValue enter(String text) =>
        format.formatEditUpdate(_typed(text, text.length), _typed('$text\n', text.length + 1));
    expect(enter('- milk'), _typed('- milk\n- ', 9));
    expect(enter('- [x] milk'), _typed('- [x] milk\n- [ ] ', 17));
    expect(enter('- milk\n- '), _typed('- milk\n', 7));
    expect(enter('milk'), _typed('milk\n', 5));
    expect(enter('# Title'), _typed('# Title\n', 8));
  });
}
