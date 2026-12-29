import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

/// Avisa a la app abierta de que la sesión cambió desde fuera (los botones de
/// la notificación o del widget corren en otro isolate del mismo proceso).
class SessionSignal {
  static const _portName = 'book_tracker_session';
  static final _changes = StreamController<void>.broadcast();
  static ReceivePort? _port;

  static Stream<void> get changes => _changes.stream;

  /// Lo llama la app al arrancar.
  static void listen() {
    _port?.close();
    final port = _port = ReceivePort()..listen((_) => _changes.add(null));
    // Puede quedar registrado el de una ejecución anterior del mismo proceso
    IsolateNameServer.removePortNameMapping(_portName);
    IsolateNameServer.registerPortWithName(port.sendPort, _portName);
  }

  /// Lo llama el isolate en segundo plano. Sin app abierta no hace nada.
  static void notifyApp() => IsolateNameServer.lookupPortByName(_portName)?.send(null);
}
