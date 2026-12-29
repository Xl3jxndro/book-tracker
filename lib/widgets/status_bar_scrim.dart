import 'package:material_ui/material_ui.dart';

/// Franja detrás de la barra de estado para pantallas sin AppBar: al
/// desplazar, el contenido no se mezcla con la hora y los iconos. Arriba del
/// todo no se ve.
class StatusBarScrim extends StatefulWidget {
  /// Por defecto, el fondo de la pantalla.
  final Color? color;

  /// La lista desplazable (vertical).
  final Widget child;

  const StatusBarScrim({super.key, this.color, required this.child});

  @override
  State<StatusBarScrim> createState() => _StatusBarScrimState();
}

class _StatusBarScrimState extends State<StatusBarScrim> {
  bool _scrolled = false;

  bool _onScroll(ScrollNotification n) {
    // Solo la lista principal: dentro puede haber otras (gráficos, filtros)
    if (n.depth == 0 && n.metrics.axis == Axis.vertical) {
      final scrolled = n.metrics.pixels > 4;
      if (scrolled != _scrolled) setState(() => _scrolled = scrolled);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => Stack(
        children: [
          NotificationListener<ScrollNotification>(onNotification: _onScroll, child: widget.child),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: MediaQuery.of(context).padding.top,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _scrolled ? 1 : 0,
                duration: const Duration(milliseconds: 150),
                child: ColoredBox(color: widget.color ?? Theme.of(context).scaffoldBackgroundColor),
              ),
            ),
          ),
        ],
      );
}
