import 'dart:convert';
import 'dart:io';

import 'package:book_tracker/database/database.dart';
import 'package:book_tracker/l10n/app_localizations_en.dart';
import 'package:book_tracker/l10n/app_localizations_es.dart';
import 'package:book_tracker/providers/database_provider.dart';
import 'package:book_tracker/screens/home_screen.dart';
import 'package:book_tracker/screens/stats_screen.dart';
import 'package:book_tracker/services/book_api_service.dart';
import 'package:book_tracker/services/year_summary.dart';
import 'package:book_tracker/widgets/year_summary_card.dart';
import 'package:book_tracker/services/backup_service.dart';
import 'package:book_tracker/services/book_format.dart';
import 'package:book_tracker/services/goodreads_import.dart';
import 'package:book_tracker/services/library_export_service.dart';
import 'package:book_tracker/services/reading_calendar.dart';
import 'package:book_tracker/services/session_goal.dart';
import 'package:book_tracker/theme/app_theme.dart';
import 'package:book_tracker/widgets/add_book_sheet.dart';
import 'package:book_tracker/widgets/book_card.dart';
import 'package:book_tracker/widgets/finish_review_sheet.dart';
import 'package:book_tracker/widgets/timer_widget.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:intl/date_symbol_data_local.dart';
import 'package:http/testing.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

/// Esquema de la versión 9 (1.2.0 a 1.5.0).
const _v9Schema = [
  'CREATE TABLE "books" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, "title" TEXT NOT NULL, "author" TEXT NOT NULL, "total_pages" INTEGER NOT NULL, "read_pages" INTEGER NOT NULL DEFAULT 0, "total_read_time" INTEGER NOT NULL DEFAULT 0, "status" INTEGER NOT NULL DEFAULT 0, "category" TEXT NULL DEFAULT \'General\', "cover_url" TEXT NULL, "rating" INTEGER NULL DEFAULT 0, "started_at" INTEGER NULL, "finished_at" INTEGER NULL)',
  'CREATE TABLE "notes" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, "book_id" INTEGER NOT NULL REFERENCES books (id) ON DELETE CASCADE, "content" TEXT NOT NULL, "page_number" INTEGER NULL, "created_at" INTEGER NOT NULL DEFAULT (CAST(strftime(\'%s\', CURRENT_TIMESTAMP) AS INTEGER)), "is_favorite" INTEGER NOT NULL DEFAULT 0 CHECK ("is_favorite" IN (0, 1)))',
  'CREATE TABLE "reading_sessions" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, "book_id" INTEGER NOT NULL REFERENCES books (id) ON DELETE CASCADE, "seconds" INTEGER NOT NULL, "pages_read" INTEGER NOT NULL DEFAULT 0, "date" INTEGER NOT NULL DEFAULT (CAST(strftime(\'%s\', CURRENT_TIMESTAMP) AS INTEGER)))',
];

final _es = AppLocalizationsEs();
final _en = AppLocalizationsEn();

Book _book({
  int id = 1,
  BookFormat format = BookFormat.paper,
  ProgressUnit unit = ProgressUnit.pages,
  int read = 120,
  int total = 480,
  int status = 1,
  int seconds = 0,
}) =>
    Book(
      id: id,
      title: 'Dune',
      author: 'Herbert',
      totalPages: total,
      readPages: read,
      totalReadTime: seconds,
      status: status,
      category: 'General',
      format: format.index,
      progressUnit: unit.index,
    );

// 3 h 20 min de 11 h 20 min
Book _audio({int read = 200, int total = 680, int status = 1}) =>
    _book(format: BookFormat.audiobook, unit: ProgressUnit.minutes, read: read, total: total, status: status);
Book _percent({int read = 25, int status = 1}) =>
    _book(format: BookFormat.ebook, unit: ProgressUnit.percent, read: read, total: 100, status: status);

BooksCompanion _row(Book b) => b.toCompanion(true).copyWith(id: const Value.absent());

AppDatabase _memoryDb() {
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  addTearDown(db.close);
  return db;
}

void main() {
  test('migración 9 → 10: los libros quedan en papel y no cambia nada más', () async {
    final tmp = Directory.systemTemp.createTempSync('migration10');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final file = File(p.join(tmp.path, 'db.sqlite'));
    final raw = sqlite3.open(file.path);
    for (final sql in _v9Schema) {
      raw.execute(sql);
    }
    raw.execute("INSERT INTO books VALUES (1, 'La Divina Comedia', 'Dante', 480, 10, 900, 1, 'Poesía', '/c.jpg', 4, 1767000000, NULL)");
    raw.execute("INSERT INTO notes (book_id, content, page_number, is_favorite) VALUES (1, 'Una cita', 12, 1)");
    raw.execute('INSERT INTO reading_sessions (book_id, seconds, pages_read, date) VALUES (1, 900, 10, 1767000000)');
    raw.execute('PRAGMA user_version = 9');
    raw.close();

    final db = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(db.close);
    final book = (await db.select(db.books).get()).single;
    expect((book.title, book.author, book.totalPages, book.readPages), ('La Divina Comedia', 'Dante', 480, 10));
    expect((book.totalReadTime, book.status, book.category, book.coverUrl, book.rating), (900, 1, 'Poesía', '/c.jpg', 4));
    expect(book.startedAt, isNotNull);
    expect((book.bookFormat, book.unit), (BookFormat.paper, ProgressUnit.pages));
    final note = (await db.select(db.notes).get()).single;
    expect((note.pageNumber, note.isFavorite, note.unit), (12, true, ProgressUnit.pages));
    final session = (await db.select(db.readingSessions).get()).single;
    expect((session.seconds, session.pagesRead), (900, 10));
    expect((await db.customSelect('PRAGMA user_version').getSingle()).read<int>('user_version'), 10);
  });

  test('textos de progreso de cada formato', () {
    expect(_book().progressDetail(_es), '120 de 480 páginas');
    expect(_audio().progressDetail(_es), '3 h 20 min de 11 h 20 min');
    expect(_audio().progressDetail(_en), '3 h 20 min of 11 h 20 min');
    expect(_audio().progressCompact(_es), '3 h 20 min / 11 h 20 min');
    expect(_percent().progressDetail(_es), 'Ebook');
    expect(_percent().progressPercent, 25);

    expect(bookStatusLine(_audio()), 'Escuchando · 29%');
    expect(bookStatusLine(_audio(read: 0, status: 0)), 'Pendiente · 11 h 20 min');
    expect(bookStatusLine(_audio(read: 0, total: 0, status: 0)), 'Pendiente');
    expect(bookStatusLine(_percent(read: 0, status: 0)), 'Pendiente');
    expect(bookStatusLine(_audio(status: 3)), 'Abandonado · 29%');
    expect(finishSummary(_audio(read: 680, status: 2)), 'audiolibro de 11 h 20 min');
    expect(finishSummary(_percent(read: 100, status: 2)), isEmpty);
  });

  test('al cambiar de medida se conserva la proporción y nunca termina un libro solo', () {
    expect(convertProgress(_book(), 680), 170);
    expect(convertProgress(_audio(read: 170), 480), 120);
    expect(convertProgress(_book(read: 479), 100), 99);
    expect(convertProgress(_book(read: 480, status: 2), 680), 680);
    expect(convertProgress(_book(read: 0, total: 0), 680), 0);
  });

  test('audiolibros y porcentajes no suman páginas, pero sí tiempo y día de lectura', () async {
    final db = _memoryDb();
    final paper = await db.insertBook(_row(_book(read: 0, status: 0)));
    final audio = await db.insertBook(_row(_audio(read: 0, status: 0)));
    final percent = await db.insertBook(_row(_percent(read: 0, status: 0)));
    await db.logProgress(paper, 20, additionalSeconds: 600);
    await db.logProgress(audio, 200, additionalSeconds: 1200);
    await db.logProgress(audio, 230); // segunda vez el mismo día
    await db.logProgress(percent, 40); // a mano, sin cronómetro

    final sessions = {for (final s in await db.select(db.readingSessions).get()) s.bookId: s};
    expect((sessions[paper]!.pagesRead, sessions[paper]!.seconds), (20, 600));
    expect((sessions[audio]!.pagesRead, sessions[audio]!.seconds), (0, 1200));
    expect((sessions[percent]!.pagesRead, sessions[percent]!.seconds), (0, 0));
    expect(readingByDay([sessions[percent]!]).values.single.hasReading, isTrue);

    await db.logProgress(audio, 9999);
    final done = (await db.select(db.books).get()).firstWhere((b) => b.id == audio);
    expect((done.readPages, done.status), (680, 2));
  });

  test('metas de sesión en cada unidad', () {
    const minute = SessionGoal.page(200, unit: ProgressUnit.minutes);
    const percent = SessionGoal.page(50, unit: ProgressUnit.percent);
    expect((minute.encode(), percent.encode(), const SessionGoal.page(150).encode()), ('m:200', 'c:50', 'p:150'));
    for (final g in const [minute, percent, SessionGoal.page(150), SessionGoal.time(30)]) {
      expect(SessionGoal.decode(g.encode()), g);
    }
    expect(minute == const SessionGoal.page(200), isFalse);
    expect(minute.label, 'hasta 3 h 20 min');
    expect(percent.label, 'hasta 50%');
  });

  test('respaldo: ida y vuelta de los formatos, y uno antiguo queda en papel', () async {
    final source = _memoryDb();
    final id = await source.insertBook(_row(_audio()));
    await source.insertBook(_row(_percent()));
    await source.insertNote(NotesCompanion.insert(
        bookId: id, content: 'cita', pageNumber: const Value(83), pageUnit: Value(ProgressUnit.minutes.index)));
    final json = jsonDecode(LibraryExportService.buildJson(
      books: await source.select(source.books).get(),
      notes: await source.select(source.notes).get(),
      sessions: const [],
      schemaVersion: source.schemaVersion,
      exportedAt: DateTime(2027),
    )) as Map<String, dynamic>;
    final dir = Directory.systemTemp.createTempSync('fmt_backup');
    addTearDown(() => dir.deleteSync(recursive: true));

    Future<AppDatabase> restore() async {
      final db = _memoryDb();
      await BackupService.restore(
        db,
        BackupPreview(
          exportedAt: null,
          books: (json['books'] as List).cast(),
          notes: (json['notes'] as List).cast(),
          sessions: const [],
          coverFiles: const {},
        ),
        coversDir: dir.path,
      );
      return db;
    }

    final db = await restore();
    final books = await db.select(db.books).get();
    expect([for (final b in books) (b.bookFormat, b.unit, b.readPages, b.totalPages)], [
      (BookFormat.audiobook, ProgressUnit.minutes, 200, 680),
      (BookFormat.ebook, ProgressUnit.percent, 25, 100),
    ]);
    expect((await db.select(db.notes).get()).single.positionLabel(_es), '1 h 23 min');

    for (final b in json['books'] as List) {
      (b as Map).remove('format');
      b.remove('progress_unit');
    }
    (json['notes'] as List).single.remove('page_unit');
    final old = await restore();
    expect((await old.select(old.books).get()).every((b) => b.bookFormat == BookFormat.paper && b.usesPages), isTrue);
    expect((await old.select(old.notes).get()).single.positionLabel(_es), 'Página 83');
  });

  test('CSV: los minutos no aparecen en las columnas de páginas', () {
    final rows = const LineSplitter().convert(LibraryExportService.buildCsv(books: [_book(), _audio(), _percent()], notes: const []));
    expect(rows[0], endsWith('Formato,Minutos escuchados,Duración (min)'));
    expect(rows[1], contains(',Leyendo,120,480,25,'));
    expect(rows[1], endsWith(',Papel,,'));
    expect(rows[2], contains(',Leyendo,,,29,'));
    expect(rows[2], endsWith(',Audiolibro,200,680'));
    expect(rows[3], contains(',Leyendo,,,25,'));
  });

  test('Goodreads: el formato sale de la encuadernación', () async {
    const csv = 'Title,Author,Exclusive Shelf,Number of Pages,Binding\n'
        'A,X,read,300,Paperback\nB,X,read,250,Kindle Edition\nC,X,read,11,Audible Audio\nD,X,to-read,200,\n';
    final preview = GoodreadsImport.parse(csv);
    expect([for (final b in preview.books) (b.format, b.pages)], [
      (BookFormat.paper, 300),
      (BookFormat.ebook, 250),
      (BookFormat.audiobook, 0),
      (BookFormat.paper, 200),
    ]);
    final db = _memoryDb();
    await GoodreadsImport.import(db, preview.books);
    expect([for (final b in await db.select(db.books).get()) b.unit],
        [ProgressUnit.pages, ProgressUnit.pages, ProgressUnit.minutes, ProgressUnit.pages]);
  });

  test('biblioteca: filtro por formato y orden por largo con formatos mezclados', () async {
    final books = [
      _book(id: 1, total: 200),
      _audio().copyWith(id: 2), // 680 min ≈ 340 páginas
      _percent().copyWith(id: 3),
      _book(id: 4, total: 480, format: BookFormat.ebook),
    ];
    final container = ProviderContainer(overrides: [booksStreamProvider.overrideWith((ref) => Stream.value(books))]);
    addTearDown(container.dispose);
    container.listen(filteredBooksProvider, (_, _) {});
    await container.read(booksStreamProvider.future);
    List<int> ids() => [for (final b in container.read(filteredBooksProvider).value!) b.id];

    container.read(sortOptionProvider.notifier).set(BookSortOption.longest);
    expect(ids(), [4, 2, 1, 3]);
    container.read(selectedFilterProvider.notifier).set('format_1');
    expect(ids(), [4, 3]);
    container.read(selectedFilterProvider.notifier).set('format_2');
    expect(ids(), [2]);
  });

  testWidgets('sin portada, el marcador lleva el icono del formato', (tester) async {
    for (final format in BookFormat.values) {
      for (final width in [28.0, 60.0, 150.0]) {
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.light,
          home: Center(child: BookCover(path: null, format: format, width: width, height: width * 1.5)),
        ));
        expect(find.byIcon(format.icon), findsOneWidget);
        expect(tester.getSize(find.byType(FittedBox)).width, closeTo(width * 0.42, 0.1));
        expect(tester.takeException(), isNull);
      }
    }
  });

  test('portada sugerida: solo si coinciden título y autor', () {
    BookModel r(String title, String author) => BookModel(title: title, author: author, pageCount: 0);
    expect(BookApiService.isSameBook('Hábitos atómicos', 'james clear', r('Habitos Atomicos: cambios pequeños', 'James Clear')), isTrue);
    expect(BookApiService.isSameBook('Satanás', 'Mario Mendoza', r('Satanas', 'Mendoza')), isTrue);
    expect(BookApiService.isSameBook('Dune', 'Herbert', r('Dune', 'Otro Autor')), isFalse);
    expect(BookApiService.isSameBook('It', 'Stephen King', r('Itinerario', 'Stephen King')), isFalse);
    expect(BookApiService.isSameBook('Titulo', 'Autor', r('Titulo', 'Autor desconocido')), isTrue);
  });

  test('mi año lector separa leer y escuchar y cuenta por formato', () {
    final end = DateTime(2026, 5, 2);
    final books = [
      _book(id: 1, status: 2).copyWith(finishedAt: Value(end)),
      _audio(read: 680, status: 2).copyWith(id: 2, finishedAt: Value(end)),
      _audio(read: 680, status: 2).copyWith(id: 3, finishedAt: Value(DateTime(2025))),
    ];
    ReadingSession s(int id, int book, int sec) => ReadingSession(id: id, bookId: book, seconds: sec, pagesRead: 0, date: end);
    final y = YearSummary.compute(year: 2026, books: books, sessions: [s(1, 1, 3600), s(2, 2, 1800)]);
    expect((y.secondsRead, y.secondsListened, y.readingTimeLabel, y.listeningTimeLabel), (5400, 1800, '1 h', '30 min'));
    expect(y.finishedByFormat, {BookFormat.paper: 1, BookFormat.ebook: 0, BookFormat.audiobook: 1});
    expect((y.audioMinutesFinished, y.hasFormats), (680, true));
    expect(YearSummary.compute(year: 2026, books: books.take(1).toList(), sessions: const []).hasFormats, isFalse);
  });

  testWidgets('la tarjeta del año cabe con todo lleno y formatos', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: YearSummaryCard(
          summary: YearSummary(
            year: 2026,
            booksFinished: 123,
            goal: 100,
            pagesRead: 1234567,
            secondsRead: 999 * 3600 + 59 * 60,
            secondsListened: 400 * 3600,
            finishedByFormat: const {BookFormat.paper: 80, BookFormat.ebook: 23, BookFormat.audiobook: 20},
            audioMinutesFinished: 400 * 60 + 25,
            readingDays: 365,
            longestStreak: 365,
            topCategory: 'Ciencia ficción y fantasía épica',
            recentFinished: [_audio(), _percent(), _book()],
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(find.text('20 audiolibros · 400 h 25 min'), findsOneWidget);
    expect(find.text('599 h 59 min'), findsOneWidget);
    expect(find.text('escuchando'), findsOneWidget);
    expect(find.byIcon(Icons.headphones_rounded), findsNWidgets(2));
  });

  group('pantallas', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<void> pump(WidgetTester tester, AppDatabase db, Widget child, {Size size = const Size(390, 1100)}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
      await tester.pumpWidget(ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(theme: AppTheme.light, home: Scaffold(body: child)),
      ));
      await tester.pumpAndSettle();
    }

    Finder field(String label) => find.widgetWithText(TextFormField, label);
    Future<void> save(WidgetTester tester, String button) async {
      await tester.ensureVisible(find.text(button));
      await tester.tap(find.text(button));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();
    }

    testWidgets('añadir un audiolibro pide horas y minutos, no páginas', (tester) async {
      final db = _memoryDb();
      await pump(tester, db, const AddBookSheet());
      expect(field('Páginas'), findsOneWidget);
      await tester.tap(find.text('Audiolibro'));
      await tester.pumpAndSettle();
      expect(field('Páginas'), findsNothing);

      await tester.enterText(field('Título del libro'), 'Dune');
      await tester.enterText(field('Autor'), 'Herbert');
      await save(tester, _es.addBookAddToCollection);
      expect(find.text('Indica la duración'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('audio_hours')), '11');
      await tester.enterText(find.byKey(const Key('audio_minutes')), '75');
      await tester.pumpAndSettle();
      expect(find.text('De 0 a 59'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('audio_minutes')), '20');
      await save(tester, _es.addBookAddToCollection);
      final book = (await tester.runAsync(() => db.select(db.books).get()))!.single;
      expect((book.bookFormat, book.unit, book.totalPages), (BookFormat.audiobook, ProgressUnit.minutes, 680));
      expect(tester.takeException(), isNull);
    });

    testWidgets('pasar un libro de papel a audiolibro avisa y convierte el avance', (tester) async {
      final db = _memoryDb();
      final book = (await tester.runAsync(() async {
        await db.insertBook(_row(_book()));
        return db.select(db.books).getSingle();
      }))!;
      await pump(tester, db, AddBookSheet(bookToEdit: book));
      await tester.tap(find.text('Audiolibro'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('audio_hours')), '11');
      await tester.enterText(find.byKey(const Key('audio_minutes')), '20');
      await tester.pumpAndSettle();
      expect(find.text('Tu avance se pasará a la nueva medida: de pág. 120 a 2 h 50 min.'), findsOneWidget);
      await save(tester, _es.addBookUpdateLibrary);
      final after = (await tester.runAsync(() => db.select(db.books).getSingle()))!;
      expect((after.bookFormat, after.readPages, after.totalPages, after.status), (BookFormat.audiobook, 170, 680, 1));
    });

    testWidgets('un ebook por porcentaje no pide páginas', (tester) async {
      final db = _memoryDb();
      await pump(tester, db, const AddBookSheet(), size: const Size(320, 1100));
      await tester.tap(find.text('Ebook'));
      await tester.pumpAndSettle();
      expect(field('Páginas'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Porcentaje'));
      await tester.pumpAndSettle();
      expect(field('Páginas'), findsNothing);
      await tester.enterText(field('Título del libro'), 'Dune');
      await tester.enterText(field('Autor'), 'Herbert');
      await save(tester, _es.addBookAddToCollection);
      final book = (await tester.runAsync(() => db.select(db.books).getSingle()))!;
      expect((book.bookFormat, book.unit, book.totalPages), (BookFormat.ebook, ProgressUnit.percent, 100));
      expect(tester.takeException(), isNull);
    });

    testWidgets('libro escrito a mano: propone su portada y solo la pone si se acepta', (tester) async {
      final tmp = Directory.systemTemp.createTempSync('fmt_cover');
      addTearDown(() => tmp.deleteSync(recursive: true));
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'), (_) async => tmp.path);
      final png = File('assets/icon/app_icon.png').readAsBytesSync();
      final requests = <Uri>[];
      final api = BookApiService(
        googleApiKey: '',
        client: MockClient((r) async {
          requests.add(r.url);
          if (r.url.host.startsWith('covers')) return http.Response.bytes(png, 200, headers: {'content-type': 'image/png'});
          return http.Response(jsonEncode({
            'docs': [
              {'title': 'Dune Messiah', 'author_name': ['Otra Persona'], 'cover_i': 1},
              {'title': 'Dune', 'author_name': ['Frank Herbert'], 'cover_i': 2},
            ],
          }), 200);
        }),
      );
      final db = _memoryDb();
      await pump(tester, db, AddBookSheet(bookApi: api));
      await tester.enterText(field('Título del libro'), 'Dune');
      await tester.enterText(field('Autor'), 'Herbert');
      await tester.pump(const Duration(milliseconds: 500));
      expect(requests, isEmpty, reason: 'espera a que se deje de escribir');
      await tester.pump(const Duration(milliseconds: 800));
      // La descarga escribe un archivo de verdad: alternar E/S real y bombeo
      for (var i = 0; i < 40 && find.text('¿Es esta la portada?').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(requests.last.path, '/b/id/2-M.jpg');
      expect(find.text('¿Es esta la portada?'), findsOneWidget);
      expect(find.byIcon(Icons.add_a_photo_rounded), findsOneWidget, reason: 'aún sin portada');
      await tester.tap(find.text('Usar'));
      await tester.pumpAndSettle();
      expect(find.text('¿Es esta la portada?'), findsNothing);
      expect(find.byIcon(Icons.add_a_photo_rounded), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Estadísticas separa leer de escuchar', (tester) async {
      await initializeDateFormatting('es');
      final db = _memoryDb();
      await tester.runAsync(() async {
        final paper = await db.insertBook(_row(_book(read: 0, status: 0)));
        final audio = await db.insertBook(_row(_audio(read: 0, status: 0)));
        await db.logProgress(paper, 20, additionalSeconds: 1200);
        await db.logProgress(audio, 680, additionalSeconds: 2400);
      });
      await pump(tester, db, const StatsScreen(), size: const Size(390, 4000));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();
      expect(find.text('Tiempo leído'), findsOneWidget);
      expect(find.text('Tiempo escuchado'), findsOneWidget);
      expect(find.text('Lectura'), findsOneWidget);
      expect(find.text('Escucha'), findsOneWidget);
      expect(find.text('Primera Escucha'), findsOneWidget);
      expect(find.text('Buen Oído'), findsOneWidget);
      expect(tester.takeException(), isNull);
      // Suelta los streams de Drift con el reloj de la prueba aún en marcha: si
      // no, cerrar la base de datos se queda esperando para siempre
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('al terminar de escuchar propone avanzar lo que duró la sesión', (tester) async {
      final db = _memoryDb();
      final book = (await tester.runAsync(() async {
        await db.insertBook(_row(_audio()));
        return db.select(db.books).getSingle();
      }))!;
      await pump(tester, db, SingleChildScrollView(child: TimerWidget(book: book)));
      tester.state<TimerWidgetState>(find.byType(TimerWidget)).showFinishDialog(25 * 60);
      await tester.pumpAndSettle();
      expect(find.text('¿En qué minuto quedaste?'), findsOneWidget);
      expect(find.widgetWithText(TextField, '3'), findsOneWidget); // 200 + 25 = 3 h 45 min
      expect(find.widgetWithText(TextField, '45'), findsOneWidget);
      expect(find.text('/ 11 h 20 min'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, '3'), '12');
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(_es.timerCannotExceedTotal), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
