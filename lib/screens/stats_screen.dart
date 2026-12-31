import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../widgets/status_bar_scrim.dart';
import '../providers/database_provider.dart';
import '../providers/today_provider.dart';
import '../widgets/reading_challenge_card.dart';
import '../widgets/reading_calendar.dart';
import '../services/reading_calendar.dart' show chartAxisMax;
import '../widgets/share_year_summary.dart';
import '../widgets/streak_save_sheet.dart';
import '../widgets/native_ad_card.dart';
import '../services/ad_helper.dart';
import '../services/streak.dart';
import '../services/streak_save.dart';
import '../providers/streak_save_provider.dart';
import '../services/book_format.dart';
import '../services/year_summary.dart';
import '../services/reading_challenge.dart';
import '../providers/yearly_goal_provider.dart';
import '../database/database.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';
import '../providers/daily_goal_provider.dart';
import '../widgets/skeleton_loader.dart';
import '../l10n/l10n.dart';

class StatsScreen extends ConsumerStatefulWidget {
  const StatsScreen({super.key});

  @override
  ConsumerState<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends ConsumerState<StatsScreen> {
  int? selectedDayIndex;

  String _formatReadingTime(int totalSeconds) {
    if (totalSeconds <= 0) return '0m';
    final duration = Duration(seconds: totalSeconds);
    if (duration.inHours > 0) return '${duration.inHours}h ${duration.inMinutes.remainder(60)}m';
    return '${duration.inMinutes}m';
  }

  void _shareYear(List<Book> books, List<ReadingSession> sessions) {
    final year = ref.read(todayProvider).year;
    final summary = YearSummary.compute(
      year: year,
      books: books,
      sessions: sessions,
      goal: ref.read(yearlyGoalProvider(year)),
      savedDays: ref.read(streakSaveProvider).savedDays,
    );
    if (summary.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(context.l10n.statsShareEmpty(year)),
      ));
      return;
    }
    showYearSummaryShare(context, summary);
  }

  @override
  Widget build(BuildContext context) {
    final booksAsync = ref.watch(booksStreamProvider);
    final sessionsAsync = ref.watch(sessionsStreamProvider);
    // Redibuja al cambiar el día (racha, mapa de calor y gráfico usan "hoy")
    ref.watch(todayProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: context.cs.surface,
      body: booksAsync.when(
        data: (books) => sessionsAsync.when(
          data: (sessions) => _buildMainLayout(books, sessions, isDark),
          loading: () => const SingleChildScrollView(child: StatsSkeleton()),
          error: (e, _) => Center(child: Text(context.l10n.statsError('$e'))),
        ),
        loading: () => const SingleChildScrollView(child: StatsSkeleton()),
        error: (e, _) => Center(child: Text(context.l10n.statsError('$e'))),
      ),
    );
  }

  Widget _buildMainLayout(List<Book> books, List<ReadingSession> sessions, bool isDark) {
    final theme = Theme.of(context);
    final completedBooks = ReadingChallenge.finishedCount(books);
    // Las sesiones guardan el historial (no se pierde al "Releer"), pero los datos
    // anteriores a que existieran pueden estar solo en el libro: tomamos el mayor.
    final pagesFromBooks = books.fold<int>(0, (sum, b) => b.usesPages ? sum + b.readPages : sum);
    final pagesFromSessions = sessions.fold<int>(0, (sum, s) => sum + s.pagesRead);
    final totalPagesRead = math.max(pagesFromBooks, pagesFromSessions);
    final totalSeconds = sessions.fold<int>(0, (sum, s) => sum + s.seconds);
    final listened = listenedSeconds(sessions, books);
    final finishedByFormat = countByFormat(ReadingChallenge.finishedBooks(books));
    final readingDays = StreakSave.withSavedDays(sessions.map((s) => s.date), ref.watch(streakSaveProvider).savedDays);
    final streak = ReadingStreak.current(readingDays, DateTime.now());
    final bestStreak = ReadingStreak.best(readingDays);

    return StatusBarScrim(child: ListView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(AppSpace.screen, MediaQuery.of(context).padding.top + AppSpace.md, AppSpace.screen,
          140 + MediaQuery.of(context).padding.bottom),
      children: [
        Row(
          children: [
            Expanded(child: Text(context.l10n.statsTitle, style: theme.textTheme.headlineLarge)),
            // Compartir "Mi año lector" como imagen
            IconButton(
              tooltip: context.l10n.statsShareTooltip,
              icon: const Icon(Icons.ios_share_rounded, size: 22),
              style: IconButton.styleFrom(
                fixedSize: const Size(44, 44),
                backgroundColor: context.cs.surfaceContainerHigh,
                foregroundColor: context.cs.onSurface,
              ),
              onPressed: () => _shareYear(books, sessions),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.lg),
        _buildStreakTile(streak, bestStreak, readingDays, theme),
        const SizedBox(height: AppSpace.sm),
        Row(
          children: [
            Expanded(child: _buildTodayTile(theme)),
            const SizedBox(width: AppSpace.sm),
            Expanded(child: _smallTile(context.l10n.statsBooksRead, '$completedBooks', theme)),
          ],
        ),
        const SizedBox(height: AppSpace.sm),
        Row(
          children: [
            Expanded(child: _smallTile(context.l10n.statsPages, NumberFormat.decimalPattern(context.languageCode).format(totalPagesRead), theme)),
            const SizedBox(width: AppSpace.sm),
            Expanded(child: _smallTile(context.l10n.statsTotalTime, _formatReadingTime(totalSeconds), theme)),
          ],
        ),
        const SizedBox(height: AppSpace.sm),
        // El total, repartido: solo si se ha escuchado al menos un minuto
        if (listened >= 60) ...[
          Row(
            children: [
              Expanded(child: _smallTile(context.l10n.statsTimeRead, _formatReadingTime(totalSeconds - listened), theme)),
              const SizedBox(width: AppSpace.sm),
              Expanded(child: _smallTile(context.l10n.statsTimeListened, _formatReadingTime(listened), theme)),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
        ],
        // Solo si hay libros en más formatos que papel
        if (completedBooks > 0 && books.any((b) => b.bookFormat != BookFormat.paper)) ...[
          _buildFormatsTile(finishedByFormat, theme),
          const SizedBox(height: AppSpace.sm),
        ],
        ReadingChallengeCard(books: books),
        const SizedBox(height: AppSpace.sm),
        _tile(child: _buildMonthlyActivityChart(sessions, books, isDark)),
        const SizedBox(height: AppSpace.sm),
        _tile(
          child: ReadingCalendar(
            sessions: sessions,
            books: books,
            savedDays: ref.watch(streakSaveProvider).savedDays,
          ),
        ),
        if (Platform.isAndroid) NativeAdCard(adUnitId: AdHelper.statsNativeAdUnitId, margin: const EdgeInsets.only(top: AppSpace.sm)),
        const SizedBox(height: AppSpace.sm),
        _tile(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.l10n.statsFavoriteGenres, style: theme.textTheme.titleMedium),
              const SizedBox(height: AppSpace.md),
              _buildGenreSection(books, isDark),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.xxl),
        Text(context.l10n.statsAchievementsTitle, style: theme.textTheme.headlineSmall),
        const SizedBox(height: AppSpace.sm),
        _buildAchievements(completedBooks, totalPagesRead, totalSeconds, streak, finishedByFormat, listened, isDark),
        if (Platform.isAndroid) NativeAdCard(adUnitId: AdHelper.statsNativeAdUnitId, margin: const EdgeInsets.only(top: AppSpace.md)),
      ],
    ));
  }

  /// "8 en papel · 3 ebooks · 5 audiolibros": los terminados de cada formato.
  Widget _buildFormatsTile(Map<BookFormat, int> counts, ThemeData theme) {
    final l10n = context.l10n;
    return _tile(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.statsByFormat, style: theme.textTheme.titleMedium),
          const SizedBox(height: AppSpace.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final MapEntry(key: format, value: count) in counts.entries)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(format.icon, size: 20, color: context.app.accent),
                      const SizedBox(height: 6),
                      Text('$count', style: theme.textTheme.titleLarge),
                      Text(
                        format.countLabel(l10n, count),
                        style: theme.textTheme.bodySmall?.copyWith(color: context.cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// Bloque del mosaico.
  Widget _tile({required Widget child, EdgeInsets padding = const EdgeInsets.all(20)}) => Container(
        padding: padding,
        decoration: BoxDecoration(color: context.cs.surfaceContainerLow, borderRadius: AppRadius.xxlAll),
        child: child,
      );

  /// Racha actual, la mejor y los últimos 7 días (un día salvado cuenta).
  Widget _buildStreakTile(int streak, int best, Iterable<DateTime> readingDays, ThemeData theme) {
    final cs = context.cs;
    final app = context.app;
    final days = ReadingStreak.daysOf(readingDays);
    final today = DateUtils.dateOnly(DateTime.now());
    final week = [for (var i = 6; i >= 0; i--) DateTime(today.year, today.month, today.day - i)];
    final letter = DateFormat('EEEEE', context.languageCode);

    return GestureDetector(
      // Solo en versiones de prueba: ver la oferta de "salvar racha"
      onLongPress: kDebugMode
          ? () => showStreakSaveSheet(context, StreakSaveOffer(5, DateTime(today.year, today.month, today.day - 1)))
          : null,
      child: _tile(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(context.l10n.streakCurrent, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                      Text(context.l10n.streakDays(streak),
                          style: theme.textTheme.displaySmall?.copyWith(fontFamily: theme.textTheme.titleMedium?.fontFamily, fontWeight: FontWeight.w700, color: cs.onSurface)),
                      if (best > 0)
                        Text(context.l10n.streakBest(best),
                            style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                    ],
                  ),
                ),
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(color: app.accentSoft, borderRadius: BorderRadius.circular(16)),
                  child: Icon(Icons.local_fire_department_rounded, color: app.streak),
                ),
              ],
            ),
            const SizedBox(height: AppSpace.md),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (final d in week)
                  Column(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: days.contains(d)
                              ? (d == today ? app.accent : app.accentSoft)
                              : cs.surfaceContainerHigh,
                        ),
                        child: days.contains(d)
                            ? Icon(Icons.check_rounded, size: 18, color: d == today ? app.onAccent : app.accentText)
                            : null,
                      ),
                      const SizedBox(height: 6),
                      Text(letter.format(d).toUpperCase(), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Minutos leídos hoy frente a la meta diaria (con un anillo pequeño).
  Widget _buildTodayTile(ThemeData theme) {
    final cs = context.cs;
    final seconds = ref.watch(totalTimeTodayProvider).value ?? 0;
    final goal = ref.watch(dailyGoalProvider);
    final minutes = seconds ~/ 60;
    final progress = goal > 0 ? (minutes / goal).clamp(0.0, 1.0) : 0.0;
    return _smallTile(
      context.l10n.statsToday,
      context.l10n.statsTodayProgress(minutes, goal),
      theme,
      trailing: SizedBox(
        width: 28,
        height: 28,
        child: CircularProgressIndicator(
          value: progress,
          strokeWidth: 4,
          strokeCap: StrokeCap.round,
          color: progress >= 1 ? context.app.statusFinished : context.app.accent,
          backgroundColor: cs.surfaceContainerHighest,
        ),
      ),
    );
  }

  Widget _smallTile(String label, String value, ThemeData theme, {Widget? trailing}) => _tile(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: context.cs.onSurfaceVariant)),
                  const SizedBox(height: 4),
                  Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleLarge?.copyWith(fontFamily: theme.textTheme.titleMedium?.fontFamily)),
                ],
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: AppSpace.xs), trailing],
          ],
        ),
      );

  Widget _buildMonthlyActivityChart(List<ReadingSession> sessions, List<Book> books, bool isDark) {
    final now = DateTime.now();
    final daysInMonth = DateUtils.getDaysInMonth(now.year, now.month);
    final Map<int, int> dailySeconds = {for (var i = 1; i <= daysInMonth; i++) i: 0};

    final audioIds = {for (final b in books) if (b.isAudiobook) b.id};
    final listenedByDay = <int, int>{};
    for (var s in sessions) {
      if (s.date.year == now.year && s.date.month == now.month) {
        if (audioIds.contains(s.bookId)) listenedByDay[s.date.day] = (listenedByDay[s.date.day] ?? 0) + s.seconds;
        dailySeconds[s.date.day] = (dailySeconds[s.date.day] ?? 0) + s.seconds;
      }
    }

    // Con algo escuchado este mes, cada barra separa leer (abajo) y escuchar
    final split = listenedByDay.values.any((v) => v >= 60);
    final readingColor = ChartColors.reading(Theme.of(context).brightness);
    final listeningColor = ChartColors.listening(Theme.of(context).brightness);

    // Escala del eje redonda (10, 20, 30, 60… min); sin lecturas, 0–30
    final maxMin = chartAxisMax((dailySeconds.values.fold(0, (p, c) => c > p ? c : p) / 60).ceil());
    final maxSec = maxMin * 60.0;
    // Días sin lectura: un punto en la base; con lectura, al menos visible
    double barHeightOf(int sec) => sec <= 0 ? 4.0 : (sec / maxSec * 150).clamp(6.0, 150.0);

    return Padding(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 45, bottom: 25),
            child: Wrap(
              spacing: 16,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  DateFormat.yMMMM(context.languageCode).format(now).toUpperCase(),
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: context.app.accent, letterSpacing: 1),
                ),
                if (split) ...[
                  _chartLegend(readingColor, context.l10n.statsChartReading),
                  _chartLegend(listeningColor, context.l10n.statsChartListening),
                ],
              ],
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              SizedBox(
                height: 150,
                width: 45,
                child: Row(
                  children: [
                    RotatedBox(
                      quarterTurns: 3,
                      child: Text(context.l10n.statsChartMinutes, style: TextStyle(fontSize: 8, fontWeight: FontWeight.bold, color: context.cs.onSurfaceVariant.withValues(alpha: 0.6), letterSpacing: 1.5)),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('$maxMin', style: TextStyle(fontSize: 9, color: context.cs.onSurfaceVariant, fontWeight: FontWeight.w600)),
                          Text('${maxMin ~/ 2}', style: TextStyle(fontSize: 9, color: context.cs.onSurfaceVariant)),
                          Text('0', style: TextStyle(fontSize: 9, color: context.cs.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SizedBox(
                  height: 150,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: List.generate(3, (i) => Container(height: 0.5, color: context.cs.outlineVariant)),
                      ),
                      // Ocupa todo el alto: las barras nacen en la línea del 0
                      Positioned.fill(
                        child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: List.generate(daysInMonth, (index) {
                          final day = index + 1;
                          final sec = dailySeconds[day] ?? 0;
                          final isToday = day == now.day;
                          final isSelected = selectedDayIndex == index;
                          final listened = listenedByDay[day] ?? 0;
                          final read = sec - listened;
                          final barHeight = barHeightOf(sec);

                          return Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                HapticFeedback.lightImpact();
                                setState(() => selectedDayIndex = index);
                                Future.delayed(const Duration(seconds: 3), () {
                                  if (mounted && selectedDayIndex == index) {
                                    setState(() => selectedDayIndex = null);
                                  }
                                });
                              },
                              child: Stack(
                                alignment: Alignment.bottomCenter,
                                clipBehavior: Clip.none,
                                children: [
                                  if (split && sec > 0)
                                    SizedBox(
                                      width: isSelected ? 8 : 6,
                                      height: barHeight,
                                      child: Column(
                                        children: [
                                          if (listened > 0) Expanded(flex: listened, child: _barSegment(listeningColor)),
                                          if (listened > 0 && read > 0) const SizedBox(height: 2),
                                          if (read > 0) Expanded(flex: read, child: _barSegment(readingColor)),
                                        ],
                                      ),
                                    )
                                  else
                                  AnimatedContainer(
                                    duration: const Duration(milliseconds: 300),
                                    width: isSelected ? 8 : 6,
                                    height: barHeight,
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? context.app.streak
                                          : (isToday ? context.app.accent : (sec > 0 ? (context.cs.onSurfaceVariant) : context.cs.onSurfaceVariant.withValues(alpha: 0.15))),
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                      ),
                      ),
                      // Encima de todas las barras: si no, los días siguientes lo tapan
                      if (selectedDayIndex case final index? when index < daysInMonth)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: _chartBubble(
                              index,
                              daysInMonth,
                              barHeightOf(dailySeconds[index + 1]!),
                              split ? listenedByDay[index + 1] ?? 0 : null,
                              dailySeconds[index + 1]!,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(left: 45, top: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('1', style: TextStyle(fontSize: 10, color: context.cs.onSurfaceVariant, fontWeight: FontWeight.bold)),
                Text('${(daysInMonth / 2).round()}', style: TextStyle(fontSize: 10, color: context.cs.onSurfaceVariant)),
                Text('$daysInMonth', style: TextStyle(fontSize: 10, color: context.cs.onSurfaceVariant, fontWeight: FontWeight.bold)),
              ],
            ),
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                context.l10n.statsChartDayOfMonth,
                style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: 2.5, color: context.cs.onSurfaceVariant),
              ),
            ),
          )
        ],
      ),
    );
  }

  /// Globo con los minutos del día tocado; con [listened], leer y escuchar aparte.
  Widget _chartBubble(int index, int days, double barHeight, int? listened, int seconds) {
    return LayoutBuilder(
      builder: (context, box) => Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: box.maxWidth * (index + 0.5) / days,
            bottom: barHeight + 8,
            child: FractionalTranslation(
              translation: const Offset(-0.5, 0),
              child: Material(
                elevation: 4,
                borderRadius: BorderRadius.circular(6),
                color: context.cs.onSurface,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: listened == null
                      ? Text(
                          context.l10n.statsChartBarMinutes((seconds / 60).round()),
                          style: TextStyle(color: context.cs.surface, fontSize: 9, fontWeight: FontWeight.bold),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _barValue(Icons.menu_book_rounded, seconds - listened),
                            _barValue(Icons.headphones_rounded, listened),
                          ],
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _barSegment(Color color) =>
      Container(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)));

  Widget _barValue(IconData icon, int seconds) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 10, color: context.cs.surface),
          const SizedBox(width: 3),
          Text(
            context.l10n.statsChartBarMinutes((seconds / 60).round()),
            style: TextStyle(color: context.cs.surface, fontSize: 9, fontWeight: FontWeight.bold),
          ),
        ],
      );

  Widget _chartLegend(Color color, String label) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: 6),
          Text(label, style: TextStyle(fontSize: 11, color: context.cs.onSurfaceVariant)),
        ],
      );

  Widget _buildGenreSection(List<Book> books, bool isDark) {
    final Map<String, int> genreCounts = {};
    for (var book in books) {
      final categories = (book.category ?? 'General').split(',');
      for (var cat in categories) {
        final cleanCat = cat.trim();
        if (cleanCat.isNotEmpty) genreCounts[cleanCat] = (genreCounts[cleanCat] ?? 0) + 1;
      }
    }
    final sortedGenres = genreCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final total = genreCounts.values.fold<int>(0, (sum, val) => sum + val);

    return Center(
      child: Column(
        children: [
          SizedBox(
            height: 140,
            width: 140,
            child: CustomPaint(painter: PieChartPainter(sortedGenres, total, [context.app.accent, context.cs.primary, context.app.statusPending, context.app.statusFinished], context.cs.surfaceContainerHighest)),
          ),
          const SizedBox(height: 25),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: sortedGenres.take(4).map((e) => Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: context.cs.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text("${e.key} ${total > 0 ? ((e.value / total) * 100).toInt() : 0}%", style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                )).toList(),
          )
        ],
      ),
    );
  }

  // --- LOGROS DESAFIANTES (CORTO, MEDIO Y LARGO PLAZO) ---
  Widget _buildAchievements(int completed, int pages, int seconds, int streak, Map<BookFormat, int> byFormat, int listened, bool isDark) {
    final totalHours = seconds / 3600;
    final l10n = context.l10n;

    return Column(
      children: [
        _achievementCategory(l10n.achievementCategoryEarly, isDark),
        _achievementRow(l10n.achievementHabitFormedName, l10n.achievementHabitFormedDesc, streak, 21, Icons.auto_awesome, isDark),
        _achievementRow(l10n.achievementSprinterName, l10n.achievementSprinterDesc, pages, 500, Icons.bolt_rounded, isDark),
        _achievementRow(l10n.achievementFirstListenName, l10n.achievementFirstListenDesc, byFormat[BookFormat.audiobook]!, 1, Icons.headphones_rounded, isDark),
        _achievementRow(l10n.achievementAllFormatsName, l10n.achievementAllFormatsDesc, byFormat.values.where((n) => n > 0).length, BookFormat.values.length, Icons.devices_rounded, isDark),
        
        const SizedBox(height: 20),
        
        _achievementCategory(l10n.achievementCategorySerious, isDark),
        _achievementRow(l10n.achievementVoraciousReaderName, l10n.achievementVoraciousReaderDesc, completed, 50, Icons.menu_book_rounded, isDark),
        _achievementRow(l10n.achievementHalfMarathonName, l10n.achievementHalfMarathonDesc, totalHours.toInt(), 250, Icons.timer_outlined, isDark),
        _achievementRow(l10n.achievementGoodEarName, l10n.achievementGoodEarDesc, listened ~/ 3600, 50, Icons.hearing_rounded, isDark),
        _achievementRow(l10n.achievementPureConsistencyName, l10n.achievementPureConsistencyDesc, streak, 100, Icons.local_fire_department_rounded, isDark),

        const SizedBox(height: 20),

        _achievementCategory(l10n.achievementCategoryScholar, isDark),
        _achievementRow(l10n.achievementGoldenBibliophileName, l10n.achievementGoldenBibliophileDesc, pages, 100000, Icons.whatshot, isDark, isLegendary: true),
        _achievementRow(l10n.achievementLifeAmongBooksName, l10n.achievementLifeAmongBooksDesc, totalHours.toInt(), 1000, Icons.import_contacts, isDark, isLegendary: true),
        _achievementRow(l10n.achievementUnbreakableName, l10n.achievementUnbreakableDesc, streak, 365, Icons.verified_user, isDark, isLegendary: true),
        _achievementRow(l10n.achievementLibraryMasterName, l10n.achievementLibraryMasterDesc, completed, 250, Icons.account_balance, isDark, isLegendary: true),
      ],
    );
  }

  Widget _achievementCategory(String title, bool isDark) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12, top: 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(title.toUpperCase(), 
          style: TextStyle(
            fontSize: 10, 
            fontWeight: FontWeight.w900, 
            letterSpacing: 1.5,
            color: context.cs.onSurfaceVariant
          )
        ),
      ),
    );
  }

  Widget _achievementRow(String title, String desc, num current, num target, IconData icon, bool isDark, {bool isLegendary = false}) {
    final bool unlocked = current >= target;
    final double progress = (current / target).clamp(0.0, 1.0);
    final Color activeColor = isLegendary ? context.app.rating : context.app.accent;
    
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.xs),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: unlocked ? activeColor.withValues(alpha: isDark ? 0.14 : 0.10) : context.cs.surfaceContainerLow,
          borderRadius: AppRadius.xlAll,
        ),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: unlocked ? activeColor.withValues(alpha: 0.18) : context.cs.surfaceContainerHigh,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    unlocked ? icon : Icons.lock_outline_rounded, 
                    color: unlocked ? activeColor : context.cs.onSurfaceVariant.withValues(alpha: 0.5), 
                    size: 22
                  ),
                ),
                const SizedBox(width: 15),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, 
                        style: TextStyle(
                          fontWeight: FontWeight.w800, 
                          fontSize: 15, 
                          color: unlocked ? (context.cs.onSurface) : context.cs.onSurfaceVariant,
                          letterSpacing: -0.3
                        )
                      ),
                      Text(desc, 
                        style: TextStyle(
                          fontSize: 12, 
                          color: context.cs.onSurfaceVariant
                        )
                      ),
                    ],
                  ),
                ),
                if (unlocked)
                  Icon(Icons.stars_rounded, color: activeColor, size: 20)
                else
                  Text("${(progress * 100).toInt()}%", 
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: context.cs.onSurfaceVariant)
                  ),
              ],
            ),
            const SizedBox(height: 12),
            // BARRA DE PROGRESO
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 6,
                backgroundColor: context.cs.surfaceContainerHighest,
                valueColor: AlwaysStoppedAnimation<Color>(
                  unlocked ? activeColor : activeColor.withValues(alpha: 0.4)
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PieChartPainter extends CustomPainter {
  final List<MapEntry<String, int>> data;
  final int total;
  final List<Color> colors;
  final Color trackColor;
  PieChartPainter(this.data, this.total, this.colors, this.trackColor);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.stroke..strokeWidth = 14..strokeCap = StrokeCap.round;
    final rect = Rect.fromCircle(center: Offset(size.width / 2, size.height / 2), radius: size.width / 2);
    double startAngle = -math.pi / 2;
    if (total == 0) {
      paint.color = trackColor;
      canvas.drawArc(rect, 0, 2 * math.pi, false, paint);
      return;
    }
    for (int i = 0; i < math.min(data.length, colors.length); i++) {
      final sweepAngle = (data[i].value / total) * 2 * math.pi;
      paint.color = colors[i];
      canvas.drawArc(rect, startAngle + 0.1, sweepAngle - 0.2, false, paint);
      startAngle += sweepAngle;
    }
  }
  @override bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}