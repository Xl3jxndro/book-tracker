import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:drift/drift.dart' as drift;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import '../database/database.dart';
import '../l10n/l10n.dart';
import '../providers/database_provider.dart';
import '../services/book_api_service.dart';
import '../services/book_format.dart';
import 'book_search_field.dart';
import '../screens/isbn_scanner_screen.dart';
import 'isbn_help.dart';
import '../theme/app_colors.dart';

class AddBookSheet extends ConsumerStatefulWidget {
  final Book? bookToEdit;

  /// Para pruebas: buscador de libros sin red.
  final BookApiService? bookApi;
  const AddBookSheet({super.key, this.bookToEdit, this.bookApi});

  @override
  ConsumerState<AddBookSheet> createState() => _AddBookSheetState();
}

class _AddBookSheetState extends ConsumerState<AddBookSheet> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _titleController;
  late TextEditingController _authorController;
  late TextEditingController _pagesController;
  late TextEditingController _categoryController;
  
  // Duración del audiolibro
  late TextEditingController _hoursController;
  late TextEditingController _minutesController;

  late int _selectedStatus;
  late BookFormat _format;

  /// Solo se elige en un ebook (ver [_unit]).
  bool _ebookByPercent = false;

  ProgressUnit get _unit =>
      ProgressUnit.forFormat(_format, _ebookByPercent ? ProgressUnit.percent : ProgressUnit.pages);

  /// Total escrito, en [_unit] (0 si falta o no es válido).
  int get _total => switch (_unit) {
        ProgressUnit.pages => int.tryParse(_pagesController.text.trim()) ?? 0,
        ProgressUnit.percent => 100,
        ProgressUnit.minutes =>
          (int.tryParse(_hoursController.text) ?? 0) * 60 + (int.tryParse(_minutesController.text) ?? 0),
      };

  /// Se edita un libro y su avance pasa a medirse de otra forma.
  bool get _unitChanged => widget.bookToEdit != null && widget.bookToEdit!.unit != _unit;
  File? _imagePreview;
  bool _isSaving = false;

  // Búsqueda de libros en internet (solo al añadir un libro)
  late final _bookApi = widget.bookApi ?? BookApiService();
  bool _isDownloadingCover = false;
  int _coverRequestId = 0; // evita que una descarga lenta pise una foto elegida después

  // Portada sugerida para un libro escrito a mano (nunca se pone sin confirmar)
  Timer? _coverTimer;
  String? _coverSearchKey; // último título y autor buscados
  File? _suggestedCover;

  /// Al dejar de escribir, busca la portada si el libro aún no tiene.
  void _scheduleCoverSuggestion() {
    final title = _titleController.text.trim(), author = _authorController.text.trim();
    final key = '$title|$author';
    if (key == _coverSearchKey) return; // solo cambió el cursor
    _coverSearchKey = key;
    _coverTimer?.cancel();
    if (_suggestedCover != null) setState(() => _suggestedCover = null);
    if (title.length < 2 || author.length < 3) return;
    _coverTimer = Timer(const Duration(milliseconds: 1200), () => _suggestCover(key, title, author));
  }

  Future<void> _suggestCover(String key, String title, String author) async {
    bool stale() => !mounted || key != _coverSearchKey || _imagePreview != null || _isDownloadingCover;
    if (stale()) return;
    final url = await _bookApi.findCover(title, author);
    if (url == null || stale()) return;
    try {
      final cover = await _bookApi.downloadCover(url, await getTemporaryDirectory());
      if (cover != null && !stale()) setState(() => _suggestedCover = cover);
    } catch (e) {
      debugPrint('Sugerencia de portada: $e');
    }
  }

  Widget _buildCoverSuggestion(ThemeData theme) {
    return Container(
      margin: const EdgeInsets.only(top: 20),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: context.cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(20)),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.file(_suggestedCover!, width: 48, height: 72, fit: BoxFit.cover),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(context.l10n.addBookCoverSuggestion, style: theme.textTheme.titleSmall),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.tonal(
                      style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                      onPressed: () => setState(() {
                        _imagePreview = _suggestedCover;
                        _suggestedCover = null;
                      }),
                      child: Text(context.l10n.addBookCoverUse),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(minimumSize: const Size(0, 40)),
                      onPressed: () => setState(() => _suggestedCover = null),
                      child: Text(context.l10n.addBookCoverReject),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // Escáner de ISBN
  bool _isLookingUpIsbn = false;
  String? _isbnMessage;
  bool _isbnMessageIsError = false;

  /// Abre el escáner y, con el ISBN leído, rellena el formulario.
  Future<void> _scanIsbn() async {
    FocusScope.of(context).unfocus();
    final isbn = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const IsbnScannerScreen()),
    );
    if (isbn == null || !mounted) return;

    setState(() {
      _isLookingUpIsbn = true;
      _isbnMessage = null;
    });
    try {
      final results = await _bookApi.searchByIsbn(isbn);
      if (!mounted) return;
      if (results.isEmpty) {
        setState(() {
          _isbnMessage = context.l10n.addBookIsbnNotFound(isbn);
          _isbnMessageIsError = true;
        });
        return;
      }
      setState(() {
        _isbnMessage = context.l10n.addBookIsbnFound(isbn);
        _isbnMessageIsError = false;
      });
      await _applySearchResult(results.first);
    } on BookSearchException catch (e) {
      if (mounted) {
        setState(() {
          _isbnMessage = e.message;
          _isbnMessageIsError = true;
        });
      }
    } catch (e) {
      debugPrint('Error buscando ISBN: $e');
      if (mounted) {
        setState(() {
          _isbnMessage = context.l10n.addBookIsbnSearchFailed;
          _isbnMessageIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _isLookingUpIsbn = false);
    }
  }

  // Límites definidos en la tabla Books (database.dart)
  static const _maxTextLength = 100;
  static const _maxPages = 100000;

  /// [requiredMessage]: el aviso si está vacío ("El título es obligatorio").
  String? _validateText(String? value, String requiredMessage) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return requiredMessage;
    if (text.length > _maxTextLength) return context.l10n.addBookMaxChars(_maxTextLength);
    return null;
  }

  String? _validatePages(String? value) {
    final pages = int.tryParse(value?.trim() ?? '');
    if (pages == null || pages <= 0) return context.l10n.addBookPagesRequired;
    if (pages > _maxPages) return context.l10n.addBookInvalidNumber;
    final readPages = _unitChanged ? 0 : widget.bookToEdit?.readPages ?? 0;
    if (pages < readPages) return context.l10n.addBookAlreadyRead(readPages);
    return null;
  }

  String? _validateDuration(String? _) {
    if (_total <= 0) return context.l10n.addBookDurationRequired;
    if (_total > _maxPages) return context.l10n.addBookInvalidNumber;
    final listened = _unitChanged ? 0 : widget.bookToEdit?.readPages ?? 0;
    if (_total < listened) return context.l10n.addBookAlreadyListened(ProgressUnit.minutes.short(listened));
    return null;
  }

  String? _validateMinutes(String? value) =>
      (int.tryParse(value ?? '') ?? 0) > 59 ? context.l10n.addBookMinutesInvalid : null;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.bookToEdit?.title ?? '');
    _authorController = TextEditingController(text: widget.bookToEdit?.author ?? '');
    final book = widget.bookToEdit;
    _format = book?.bookFormat ?? BookFormat.paper;
    _ebookByPercent = book?.unit == ProgressUnit.percent;
    _pagesController = TextEditingController(text: book != null && book.usesPages ? '${book.totalPages}' : '');
    // Duración aún desconocida (audiolibro importado): campos vacíos
    final minutes = book != null && book.isAudiobook && book.totalPages > 0 ? book.totalPages : null;
    _hoursController = TextEditingController(text: minutes == null ? '' : '${minutes ~/ 60}');
    _minutesController = TextEditingController(text: minutes == null ? '' : '${minutes % 60}');
    _categoryController = TextEditingController(text: widget.bookToEdit?.category ?? 'General');
    _selectedStatus = widget.bookToEdit?.status ?? 0;
    
    if (widget.bookToEdit?.coverUrl != null) {
      _imagePreview = File(widget.bookToEdit!.coverUrl!);
    }
    _titleController.addListener(_scheduleCoverSuggestion);
    _authorController.addListener(_scheduleCoverSuggestion);
    if (widget.bookToEdit != null && _imagePreview == null) _scheduleCoverSuggestion();
  }

  @override
  void dispose() {
    _coverTimer?.cancel();
    _titleController.dispose();
    _authorController.dispose();
    _pagesController.dispose();
    _hoursController.dispose();
    _minutesController.dispose();
    _categoryController.dispose();
    _bookApi.dispose();
    super.dispose();
  }

  String _fitText(String text) {
    final clean = text.trim();
    return clean.length <= _maxTextLength ? clean : clean.substring(0, _maxTextLength).trim();
  }

  /// Rellena el formulario con un resultado de la búsqueda y descarga su portada.
  Future<void> _applySearchResult(BookModel book) async {
    setState(() {
      _titleController.text = _fitText(book.title);
      _authorController.text = _fitText(book.author);
      if (book.pageCount > 0) _pagesController.text = book.pageCount.toString();
      if (book.category != null && book.category!.isNotEmpty) {
        _categoryController.text = _fitText(book.category!);
      }
    });

    final thumbnail = book.thumbnail;
    if (thumbnail == null) return;

    final requestId = ++_coverRequestId;
    setState(() => _isDownloadingCover = true);

    // Se descarga en la carpeta temporal; al guardar se copia a documentos.
    final tempDir = await getTemporaryDirectory();
    final cover = await _bookApi.downloadCover(thumbnail, tempDir);

    if (!mounted || requestId != _coverRequestId) return;
    setState(() {
      _isDownloadingCover = false;
      if (cover != null) _imagePreview = cover;
    });
    if (cover == null) {
      _coverSearchKey = null; // falló: se intenta con otra edición
      _scheduleCoverSuggestion();
    }
  }

  Future<void> _showImageSourceOptions() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        padding: EdgeInsets.fromLTRB(32, 32, 32, 32 + MediaQuery.of(context).padding.bottom),
        decoration: BoxDecoration(
          color: context.cs.surfaceContainerLow,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(40)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 40, height: 4, decoration: BoxDecoration(color: context.cs.outlineVariant, borderRadius: BorderRadius.circular(10))),
            const SizedBox(height: 24),
            Text(context.l10n.addBookChangeCover, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20)),
            const SizedBox(height: 32),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _buildSourceOption(icon: Icons.camera_rounded, label: context.l10n.addBookCamera, onTap: () => _pickImage(ImageSource.camera), isDark: isDark),
                _buildSourceOption(icon: Icons.image_rounded, label: context.l10n.addBookGallery, onTap: () => _pickImage(ImageSource.gallery), isDark: isDark),
              ],
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  Widget _buildSourceOption({required IconData icon, required String label, required VoidCallback onTap, required bool isDark}) {
    return InkWell(
      onTap: () { Navigator.pop(context); onTap(); },
      borderRadius: BorderRadius.circular(24),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: context.cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Icon(icon, color: context.app.accent, size: 32),
          ),
          const SizedBox(height: 12),
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
        ],
      ),
    );
  }

  Future<void> _pickImage(ImageSource source) async {
    final picker = ImagePicker();
    final pickedFile = await picker.pickImage(source: source, imageQuality: 70);
    if (pickedFile != null && mounted) {
      _coverRequestId++; // la foto elegida a mano manda sobre una descarga en curso
      setState(() {
        _isDownloadingCover = false;
        _imagePreview = File(pickedFile.path);
        _suggestedCover = null;
      });
    }
  }

  Future<String?> _saveImagePermanently(File image) async {
    final directory = await getApplicationDocumentsDirectory();
    if (image.path.contains(directory.path)) return image.path;
    final name = p.basename(image.path);
    final permanentImage = await image.copy('${directory.path}/$name');
    return permanentImage.path;
  }

  void _save() async {
    if (_isSaving) return;
    if (!_formKey.currentState!.validate()) {
      HapticFeedback.heavyImpact();
      return;
    }

    HapticFeedback.mediumImpact();
    setState(() => _isSaving = true);
    try {
      final db = ref.read(databaseProvider);
      final title = _titleController.text.trim();
      final author = _authorController.text.trim();
      final int totalPages = _total;
      final unit = _unit;
      final categoryText = _categoryController.text.trim();
      final category = categoryText.isEmpty ? 'General' : categoryText;

      String? finalImagePath;
      if (_imagePreview != null) finalImagePath = await _saveImagePermanently(_imagePreview!);

      final bookToEdit = widget.bookToEdit;
      if (bookToEdit == null) {
        await db.insertBook(BooksCompanion(
          title: drift.Value(title),
          author: drift.Value(author),
          totalPages: drift.Value(totalPages),
          format: drift.Value(_format.index),
          progressUnit: drift.Value(unit.index),
          category: drift.Value(category),
          status: drift.Value(_selectedStatus),
          coverUrl: drift.Value(finalImagePath),
        ));
      } else {
        // Coherencia estado/progreso: marcar "Leído" completa las páginas.
        // Si cambia la medida (papel → audiolibro), se conserva la proporción.
        final readPages = _selectedStatus == 2
            ? totalPages
            : (_unitChanged ? convertProgress(bookToEdit, totalPages) : bookToEdit.readPages);
        // Fechas de inicio y fin según el cambio de estado (mismas reglas que el progreso)
        final dates = AppDatabase.readingDatesAfter(
          oldStatus: bookToEdit.status,
          newStatus: _selectedStatus,
          startedAt: bookToEdit.startedAt,
          finishedAt: bookToEdit.finishedAt,
          hasProgress: readPages > 0,
          now: DateTime.now(),
        );
        await db.updateBook(bookToEdit.copyWith(
          title: title,
          author: author,
          totalPages: totalPages,
          readPages: readPages,
          format: _format.index,
          progressUnit: unit.index,
          category: drift.Value(category),
          status: _selectedStatus,
          coverUrl: drift.Value(finalImagePath),
          startedAt: drift.Value(dates.startedAt),
          finishedAt: drift.Value(dates.finishedAt),
        ));
        // Si cambió la portada, la anterior ya no ocupa espacio (si nadie más la usa)
        if (bookToEdit.coverUrl != finalImagePath) {
          await db.deleteCoverIfUnused(bookToEdit.coverUrl);
        }
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      debugPrint("Error guardando libro: $e");
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.l10n.addBookSaveError),
            backgroundColor: Theme.of(context).colorScheme.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isDNF = _selectedStatus == 3;

    return BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
      child: Container(
        // CORRECCIÓN: Se usa constraints para maxHeight
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 32,
          top: 16, left: 28, right: 28
        ),
        decoration: BoxDecoration(
          color: context.cs.surfaceContainerLow,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(50)),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.2), blurRadius: 40)],
        ),
        child: Form(
          key: _formKey,
          onChanged: () => setState(() {}), // el aviso de conversión depende del total
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(child: Container(width: 45, height: 5, decoration: BoxDecoration(color: context.cs.outline, borderRadius: BorderRadius.circular(10)))),
                const SizedBox(height: 32),

                if (widget.bookToEdit == null) ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: BookSearchField(service: _bookApi, onSelected: _applySearchResult)),
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 52,
                        width: 52,
                        child: IconButton.filledTonal(
                          tooltip: context.l10n.addBookScanBarcode,
                          style: IconButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                          onPressed: _isLookingUpIsbn ? null : _scanIsbn,
                          icon: _isLookingUpIsbn
                              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.qr_code_scanner_rounded),
                        ),
                      ),
                    ],
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                      onPressed: () => showIsbnHelp(context),
                      icon: const Icon(Icons.help_outline_rounded, size: 16),
                      label: Text(context.l10n.isbnHelpTitle, style: const TextStyle(fontSize: 12)),
                    ),
                  ),
                  if (_isbnMessage != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8, left: 8),
                      child: Row(
                        children: [
                          Icon(
                            _isbnMessageIsError ? Icons.info_outline_rounded : Icons.check_circle_rounded,
                            size: 16,
                            color: _isbnMessageIsError ? theme.colorScheme.error : context.app.statusFinished,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _isbnMessage!,
                              style: TextStyle(fontSize: 12, color: _isbnMessageIsError ? theme.colorScheme.error : context.app.statusFinished),
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 24),
                ],

                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GestureDetector(
                      onTap: _showImageSourceOptions,
                      child: Hero(
                        tag: 'cover_edit',
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 300),
                          height: 150, width: 105,
                          decoration: BoxDecoration(
                            color: context.cs.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(color: isDNF ? context.app.statusAbandoned.withValues(alpha: 0.4) : Colors.transparent),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.15),
                                blurRadius: 20, offset: const Offset(0, 10)
                              )
                            ],
                            image: _imagePreview != null ? DecorationImage(image: FileImage(_imagePreview!), fit: BoxFit.cover) : null,
                          ),
                          child: _isDownloadingCover
                            ? const Center(child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)))
                            : _imagePreview == null
                              ? Icon(Icons.add_a_photo_rounded, color: theme.colorScheme.primary, size: 30)
                              : isDNF ? const Center(child: Icon(Icons.heart_broken_rounded, color: Colors.white, size: 32)) : null,
                        ),
                      ),
                    ),
                    const SizedBox(width: 24),
                    Expanded(
                      child: Column(
                        children: [
                          _buildModernField(controller: _titleController, label: context.l10n.addBookTitleLabel, icon: Icons.book_rounded, isBold: true, validator: (v) => _validateText(v, context.l10n.addBookTitleRequired)),
                          const SizedBox(height: 16),
                          _buildModernField(controller: _authorController, label: context.l10n.addBookAuthorLabel, icon: Icons.person_rounded, validator: (v) => _validateText(v, context.l10n.addBookAuthorRequired)),
                        ],
                      ),
                    ),
                  ],
                ),
                
                if (_suggestedCover != null && _imagePreview == null) _buildCoverSuggestion(theme),

                const SizedBox(height: 32),
                // CORRECCIÓN: El estilo no acepta opacity, se aplica al color
                Text(
                  context.l10n.addBookDetails,
                  style: TextStyle(
                    fontWeight: FontWeight.w800, 
                    fontSize: 16, 
                    color: (context.cs.onSurface).withValues(alpha: 0.8)
                  )
                ),
                const SizedBox(height: 16),
                _buildSegments([
                  for (final f in BookFormat.values)
                    _segment(
                      label: f.label(context.l10n),
                      icon: f.icon,
                      isSelected: _format == f,
                      onTap: () => setState(() => _format = f),
                    ),
                ]),
                if (_format == BookFormat.ebook) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text(context.l10n.addBookMeasureBy, style: theme.textTheme.bodyMedium?.copyWith(color: context.cs.onSurfaceVariant)),
                      for (final byPercent in const [false, true])
                        ChoiceChip(
                          label: Text(byPercent ? context.l10n.addBookByPercent : context.l10n.addBookByPages),
                          selected: _ebookByPercent == byPercent,
                          onSelected: (_) => setState(() => _ebookByPercent = byPercent),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: _buildModernField(controller: _categoryController, label: context.l10n.addBookCategoryLabel, icon: Icons.local_offer_rounded, validator: (v) => (v?.trim().length ?? 0) > _maxTextLength ? context.l10n.addBookMaxChars(_maxTextLength) : null)),
                    if (_unit == ProgressUnit.pages) ...[
                      const SizedBox(width: 16),
                      Expanded(child: _buildModernField(controller: _pagesController, label: context.l10n.addBookPagesLabel, icon: Icons.auto_stories_rounded, isNumber: true, validator: _validatePages)),
                    ],
                  ],
                ),
                if (_format == BookFormat.audiobook) ...[
                  const SizedBox(height: 16),
                  Text(context.l10n.addBookDuration, style: theme.textTheme.bodyMedium?.copyWith(color: context.cs.onSurfaceVariant)),
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: _buildModernField(key: const Key('audio_hours'), controller: _hoursController, label: context.l10n.progressHours, icon: Icons.schedule_rounded, isNumber: true, validator: _validateDuration)),
                      const SizedBox(width: 16),
                      Expanded(child: _buildModernField(key: const Key('audio_minutes'), controller: _minutesController, label: context.l10n.progressMinutes, icon: Icons.timelapse_rounded, isNumber: true, validator: _validateMinutes)),
                    ],
                  ),
                ],
                if (_unitChanged && _selectedStatus != 2 && widget.bookToEdit!.readPages > 0 && _total > 0) ...[
                  const SizedBox(height: 12),
                  Text(
                    context.l10n.addBookFormatChangeNote(
                      widget.bookToEdit!.usesPages
                          ? context.l10n.quotesPageShort(widget.bookToEdit!.readPages)
                          : widget.bookToEdit!.unit.short(widget.bookToEdit!.readPages),
                      _unit == ProgressUnit.pages
                          ? context.l10n.quotesPageShort(convertProgress(widget.bookToEdit!, _total))
                          : _unit.short(convertProgress(widget.bookToEdit!, _total)),
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(color: context.cs.onSurfaceVariant),
                  ),
                ],
                
                const SizedBox(height: 32),
                if (widget.bookToEdit != null) ...[
                  // CORRECCIÓN: El estilo no acepta opacity, se aplica al color
                  Text(
                    context.l10n.addBookReadingStatus,
                    style: TextStyle(
                      fontWeight: FontWeight.w800, 
                      fontSize: 16, 
                      color: (context.cs.onSurface).withValues(alpha: 0.8)
                    )
                  ),
                  const SizedBox(height: 16),
                  _buildStatusSelector(isDark, theme, isDNF),
                ],

                const SizedBox(height: 40),
                
                InkWell(
                  onTap: _isSaving ? null : _save,
                  borderRadius: BorderRadius.circular(24),
                  child: Container(
                    width: double.infinity, height: 65,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      gradient: LinearGradient(
                        colors: isDNF 
                          ? [context.app.statusAbandoned.withValues(alpha: 0.75), context.app.statusAbandoned] 
                          : [theme.colorScheme.primary, theme.colorScheme.secondary.withValues(alpha: 0.8)],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: (isDNF ? context.app.statusAbandoned : theme.colorScheme.primary).withValues(alpha: 0.3),
                          blurRadius: 20, offset: const Offset(0, 10)
                        )
                      ],
                    ),
                    child: Center(
                      child: Text(
                        widget.bookToEdit == null ? context.l10n.addBookAddToCollection : context.l10n.addBookUpdateLibrary,
                        style: TextStyle(color: theme.colorScheme.onPrimary, fontSize: 17, fontWeight: FontWeight.w800, letterSpacing: 0.5),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildModernField({
    Key? key,
    required TextEditingController controller, 
    required String label, 
    required IconData icon, 
    bool isNumber = false,
    bool isBold = false,
    String? Function(String?)? validator,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextFormField(
          key: key,
          controller: controller,
          validator: validator,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          keyboardType: isNumber ? TextInputType.number : TextInputType.text,
          inputFormatters: isNumber ? [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(7)] : null,
          textCapitalization: isNumber ? TextCapitalization.none : TextCapitalization.sentences,
          style: TextStyle(
            fontSize: 16, 
            fontWeight: isBold ? FontWeight.w800 : FontWeight.w500,
            color: context.cs.onSurface
          ),
          decoration: InputDecoration(
            labelText: label,
            labelStyle: TextStyle(color: context.cs.onSurfaceVariant, fontSize: 14, fontWeight: FontWeight.w400),
            prefixIcon: Icon(icon, size: 20, color: context.app.accent.withValues(alpha: 0.5)),
            filled: true,
            fillColor: context.cs.surfaceContainerHigh,
            contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide.none),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(20), 
              borderSide: BorderSide(color: context.app.accent.withValues(alpha: 0.3), width: 1)
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStatusSelector(bool isDark, ThemeData theme, bool isDNF) => _buildSegments([
        _statusItem(0, context.l10n.statusPending, Icons.hourglass_empty_rounded),
        _format == BookFormat.audiobook
            ? _statusItem(1, context.l10n.statusListening, Icons.headphones_rounded)
            : _statusItem(1, context.l10n.statusReading, Icons.menu_book_rounded),
        _statusItem(2, context.l10n.addBookStatusRead, Icons.check_circle_rounded),
        _statusItem(3, context.l10n.addBookStatusDnf, Icons.heart_broken_rounded, isDnfColor: true),
      ]);

  Widget _statusItem(int value, String label, IconData icon, {bool isDnfColor = false}) => _segment(
        label: label,
        icon: icon,
        isSelected: _selectedStatus == value,
        color: isDnfColor ? context.app.statusAbandoned : null,
        onTap: () => setState(() => _selectedStatus = value),
      );

  /// Selector de opciones en una fila (formato y estado del libro).
  Widget _buildSegments(List<Widget> segments) {
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: context.cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(children: segments),
    );
  }

  Widget _segment({
    required String label,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
    Color? color,
  }) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: isSelected 
              ? (color ?? context.app.accent)
              : Colors.transparent,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            children: [
              Icon(icon, size: 20, color: isSelected ? context.app.onAccent : (context.cs.onSurfaceVariant)),
              const SizedBox(height: 4),
              Text(label, style: TextStyle(
                fontSize: 10, 
                fontWeight: FontWeight.bold,
                color: isSelected ? context.app.onAccent : (context.cs.onSurfaceVariant)
              )),
            ],
          ),
        ),
      ),
    );
  }
}