import 'package:book_tracker/database/database.dart';
import 'package:book_tracker/providers/database_provider.dart';
import 'package:book_tracker/services/home_widget_sync.dart';
import 'package:book_tracker/services/session_goal.dart';
import 'package:book_tracker/services/session_signal.dart';
import 'package:book_tracker/services/timer_persistence.dart';
import 'package:book_tracker/widgets/timer_widget.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// Lo que recibe Kotlin (SessionNotification.kt y el widget).
  final native = <String, Object?>{};
  setUp(() {
    native.clear();
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('home_widget'), (call) async {
      if (call.method == 'saveWidgetData') native[call.arguments['id'] as String] = call.arguments['data'];
      return true;
    });
    // "Mantener la pantalla encendida" no existe en las pruebas
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage([null]),
    );
  });

  test('sesión en curso: estado, libro, meta y textos para la notificación', () async {
    await TimerPersistence.saveSession(bookId: 7, isPaused: false, accumulatedSeconds: 90);
    await TimerPersistence.saveGoal(const SessionGoal.time(30));
    await HomeWidgetSync.refreshSessionOnly();

    expect(native['sessionNotification'], 'on', reason: 'activada por defecto');
    expect(native['sessionState'], 'running');
    expect(native['sessionBookId'], '7');
    expect(native['sessionAccumulatedMs'], '90000');
    expect(int.parse(native['sessionRunningSinceMs']! as String), greaterThan(0));
    expect(native['sessionGoal'], 'Meta: 30 min');
    expect(native['label_session_channel'], 'Sesión de lectura');
  });

  test('sin meta no queda la de la sesión anterior; al terminar no hay sesión', () async {
    await TimerPersistence.saveSession(bookId: 7, isPaused: true, accumulatedSeconds: 90);
    await HomeWidgetSync.refreshSessionOnly();
    expect(native['sessionState'], 'paused');
    expect(native.containsKey('sessionGoal'), isTrue);
    expect(native['sessionGoal'], isNull);

    await TimerPersistence.clearSession();
    await HomeWidgetSync.refreshSessionOnly();
    expect(native['sessionState'], 'none');
  });

  test('apagada en Ajustes', () async {
    SharedPreferences.setMockInitialValues({HomeWidgetSync.sessionNotificationPrefsKey: false});
    await TimerPersistence.saveSession(bookId: 7, isPaused: false, accumulatedSeconds: 0);
    await HomeWidgetSync.refreshSessionOnly();
    expect(native['sessionNotification'], 'off');
  });

  testWidgets('pausar desde la notificación actualiza el cronómetro abierto', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    const book = Book(format: 0, progressUnit: 0, id: 1, title: 'Satanás', author: 'Mendoza', totalPages: 285, readPages: 40, totalReadTime: 0, status: 1);
    await TimerPersistence.saveSession(bookId: 1, isPaused: false, accumulatedSeconds: 60);
    SessionSignal.listen();

    await tester.pumpWidget(ProviderScope(
      overrides: [databaseProvider.overrideWithValue(db)],
      child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: TimerWidget(book: book)))),
    ));
    await tester.pump();
    await tester.pump();
    expect(find.text('PAUSAR'), findsOneWidget);

    await tester.runAsync(() async {
      await TimerPersistence.togglePause();
      SessionSignal.notifyApp();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    expect(find.text('REANUDAR'), findsOneWidget);
    expect((await TimerPersistence.getActiveSession())!.isPaused, isTrue);
    await tester.pumpWidget(const SizedBox());
  });
}
