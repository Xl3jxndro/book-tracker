import 'package:material_ui/material_ui.dart';

/// Aparta el contenido de lo que el sistema pone a los lados en horizontal:
/// la barra de tres botones o el recorte de la cámara. En vertical no cambia
/// nada. Se usa por pantalla y no en toda la app: el tutorial calcula sus
/// posiciones sobre la ventana completa.
class SideInsets extends StatelessWidget {
  final Widget child;
  const SideInsets({super.key, required this.child});

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: SafeArea(top: false, bottom: false, child: child),
      );
}
