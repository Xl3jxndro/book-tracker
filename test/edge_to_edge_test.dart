import 'package:book_tracker/database/database.dart';
import 'package:book_tracker/providers/database_provider.dart';
import 'package:book_tracker/screens/quotes_screen.dart';
import 'package:book_tracker/services/voice_service.dart';
import 'package:book_tracker/widgets/add_book_sheet.dart';
import 'package:book_tracker/widgets/add_note_sheet.dart';
import 'package:book_tracker/widgets/side_insets.dart';
import 'package:book_tracker/widgets/status_bar_scrim.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Alto de la barra de tres botones de Android.
const _navBar = 48.0;

void _phone(WidgetTester tester, Size size, FakeViewPadding padding) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.padding = padding;
  tester.view.viewPadding = padding;
  addTearDown(tester.view.reset);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> openSheet(WidgetTester tester, Widget sheet) async {
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                backgroundColor: Colors.transparent,
                builder: (_) => sheet,
              ),
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets('formulario de nota: guardar queda sobre la barra de navegación', (tester) async {
    _phone(tester, const Size(400, 800), const FakeViewPadding(top: 24, bottom: _navBar));
    final note = Note(pageUnit: 0, id: 1, bookId: 1, content: 'Original', createdAt: DateTime(2026), isFavorite: false);
    await openSheet(tester, AddNoteSheet(bookId: 1, voiceService: VoiceService(), noteToEdit: note));
    expect(tester.getRect(find.text('Guardar cambios')).bottom, lessThan(800 - _navBar - 24));
  });

  testWidgets('formulario de libro: el área desplazable acaba sobre la barra de navegación', (tester) async {
    _phone(tester, const Size(400, 800), const FakeViewPadding(top: 24, bottom: _navBar));
    await openSheet(tester, const AddBookSheet());
    final scroll = find.descendant(of: find.byType(AddBookSheet), matching: find.byType(SingleChildScrollView)).first;
    expect(tester.getRect(scroll).bottom, lessThanOrEqualTo(800 - _navBar - 32));
  });

  testWidgets('Mis citas: la lista deja libre la barra de navegación al final', (tester) async {
    _phone(tester, const Size(600, 800), const FakeViewPadding(top: 24, bottom: _navBar));
    final book = Book(format: 0, progressUnit: 0, id: 1, title: 'Dune', author: 'Herbert', totalPages: 100, readPages: 0, totalReadTime: 0, status: 0);
    final quotes = [
      for (var i = 1; i <= 2; i++)
        NoteWithBook(Note(pageUnit: 0, id: i, bookId: 1, content: 'Cita $i', createdAt: DateTime(2026), isFavorite: false), book),
    ];
    await tester.pumpWidget(ProviderScope(
      overrides: [notesWithBooksProvider.overrideWith((ref) => Stream.value(quotes))],
      child: const MaterialApp(home: QuotesScreen()),
    ));
    await tester.pumpAndSettle();
    // El anuncio del final solo existe en Android; aquí no se puede crear
    expect(tester.takeException(), isUnsupportedError);
    final list = tester.widget<ListView>(find.byType(ListView));
    expect((list.padding! as EdgeInsets).bottom, 24 + _navBar);
  });

  testWidgets('en horizontal el contenido no queda bajo la barra lateral', (tester) async {
    _phone(tester, const Size(800, 400), const FakeViewPadding(left: 30, right: _navBar, top: 24));
    await tester.pumpWidget(const MaterialApp(home: SideInsets(child: Scaffold(body: SizedBox.expand(key: Key('c'))))));
    expect(tester.getRect(find.byKey(const Key('c'))), const Rect.fromLTRB(30, 0, 800 - _navBar, 400));
  });

  testWidgets('barra de estado: la franja aparece al bajar y se va al volver arriba', (tester) async {
    _phone(tester, const Size(400, 800), const FakeViewPadding(top: 24));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: StatusBarScrim(child: ListView(children: const [SizedBox(height: 3000)]))),
    ));
    final scrim = find.descendant(of: find.byType(StatusBarScrim), matching: find.byType(AnimatedOpacity));
    double opacity() => tester.widget<AnimatedOpacity>(scrim).opacity;
    expect(opacity(), 0);
    expect(tester.getRect(scrim), const Rect.fromLTRB(0, 0, 400, 24));

    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(opacity(), 1);

    await tester.drag(find.byType(ListView), const Offset(0, 600));
    await tester.pumpAndSettle();
    expect(opacity(), 0);
  });
}
