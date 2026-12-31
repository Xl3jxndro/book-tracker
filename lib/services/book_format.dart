import 'package:material_ui/material_ui.dart' show IconData, Icons;

import '../database/database.dart';
import '../l10n/app_localizations.dart';
import 'reading_calendar.dart' show formatReadingDuration;

/// Formato de un libro. El orden es el valor guardado en `Books.format`:
/// no cambiarlo ni insertar en medio.
enum BookFormat {
  paper(Icons.menu_book_rounded),
  ebook(Icons.tablet_android_rounded),
  audiobook(Icons.headphones_rounded);

  final IconData icon;
  const BookFormat(this.icon);

  static BookFormat of(int? value) =>
      value != null && value >= 0 && value < values.length ? values[value] : paper;

  String label(AppLocalizations l10n) => switch (this) {
        paper => l10n.formatPaper,
        ebook => l10n.formatEbook,
        audiobook => l10n.formatAudiobook,
      };

  /// Para acompañar a un número: "en papel", "ebooks", "audiolibros".
  String countLabel(AppLocalizations l10n, int count) => switch (this) {
        paper => l10n.statsFormatPaper(count),
        ebook => l10n.statsFormatEbook(count),
        audiobook => l10n.statsFormatAudiobook(count),
      };
}

/// En qué se mide el avance: es la unidad de `Books.totalPages` y
/// `Books.readPages` (y la de `Notes.pageNumber`). El orden es el valor
/// guardado en `Books.progressUnit` y `Notes.pageUnit`: no cambiarlo.
enum ProgressUnit {
  pages,

  /// De 0 a 100 (el total siempre es 100).
  percent,

  /// Minutos del audiolibro.
  minutes;

  static ProgressUnit of(int? value) =>
      value != null && value >= 0 && value < values.length ? values[value] : pages;

  /// La unidad válida para [format]: papel siempre en páginas, audiolibro
  /// siempre en minutos y ebook en páginas o porcentaje.
  static ProgressUnit forFormat(BookFormat format, ProgressUnit wanted) => switch (format) {
        BookFormat.paper => pages,
        BookFormat.audiobook => minutes,
        BookFormat.ebook => wanted == percent ? percent : pages,
      };

  /// Una posición sin la palabra "página": "120", "25%" o "3 h 20 min".
  String short(int value) => switch (this) {
        pages => '$value',
        percent => '$value%',
        minutes => formatReadingDuration(value * 60),
      };
}

extension BookProgress on Book {
  BookFormat get bookFormat => BookFormat.of(format);
  ProgressUnit get unit => ProgressUnit.of(progressUnit);
  bool get isAudiobook => bookFormat == BookFormat.audiobook;
  bool get usesPages => unit == ProgressUnit.pages;

  /// Avance de 0 a 1.
  double get progress => totalPages > 0 ? (readPages / totalPages).clamp(0.0, 1.0).toDouble() : 0;
  int get progressPercent => (progress * 100).toInt();

  /// "120 de 480 páginas" o "3 h 20 min de 11 h 20 min". Por porcentaje no
  /// añade nada al número grande: dice solo "Ebook".
  String progressDetail(AppLocalizations l10n) => switch (unit) {
        ProgressUnit.pages => l10n.detailsPagesOfTotal(readPages, totalPages),
        ProgressUnit.percent => bookFormat.label(l10n),
        ProgressUnit.minutes => l10n.progressTimeOfTotal(unit.short(readPages), unit.short(totalPages)),
      };

  /// Lo mismo, compacto, para el widget y la notificación.
  String progressCompact(AppLocalizations l10n) => switch (unit) {
        ProgressUnit.pages => l10n.widgetPagesInfo(readPages, totalPages),
        ProgressUnit.percent => bookFormat.label(l10n),
        ProgressUnit.minutes => '${unit.short(readPages)} / ${unit.short(totalPages)}',
      };

  /// Largo aproximado en páginas, para ordenar juntos libros de distinto
  /// formato (un audiolibro avanza unas 30 páginas por hora). 0 = desconocido.
  int get approxLength => switch (unit) {
        ProgressUnit.pages => totalPages,
        ProgressUnit.percent => 0,
        ProgressUnit.minutes => totalPages ~/ 2,
      };
}

extension NotePosition on Note {
  ProgressUnit get unit => ProgressUnit.of(pageUnit);

  /// "Página 120", "25%" o "3 h 20 min"; null si la nota no tiene posición.
  String? positionLabel(AppLocalizations l10n, {bool short = false}) {
    final value = pageNumber;
    if (value == null) return null;
    if (unit != ProgressUnit.pages) return unit.short(value);
    return short ? l10n.quotesPageShort(value) : l10n.detailsNotePage(value);
  }
}

/// Avance equivalente al cambiar la medida de un libro (de papel a
/// audiolibro, de páginas a porcentaje…): la misma proporción. Un libro sin
/// terminar nunca queda en el total, que significaría terminado.
int convertProgress(Book book, int newTotal) {
  if (newTotal <= 0) return 0;
  if (book.status == 2) return newTotal;
  return (book.progress * newTotal).round().clamp(0, newTotal - 1).toInt();
}

/// Segundos escuchados (sesiones de audiolibros). El resto es lectura.
int listenedSeconds(Iterable<ReadingSession> sessions, Iterable<Book> books) {
  final audio = {for (final b in books) if (b.isAudiobook) b.id};
  return sessions.fold(0, (sum, s) => audio.contains(s.bookId) ? sum + s.seconds : sum);
}

/// Cuántos libros hay de cada formato.
Map<BookFormat, int> countByFormat(Iterable<Book> books) => {
      for (final f in BookFormat.values) f: books.where((b) => b.bookFormat == f).length,
    };
