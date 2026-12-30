import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../services/book_format.dart';
import '../theme/app_colors.dart';

/// Campo para escribir una posición del libro en su unidad: una página, un
/// porcentaje o, en un audiolibro, horas y minutos por separado.
class PositionField extends StatefulWidget {
  final ProgressUnit unit;

  /// null = campo vacío.
  final int? initialValue;

  /// Total del libro, para el "/ 480" (null o 0 = no se muestra).
  final int? total;
  final String label;
  final String? errorText;
  final bool autofocus;
  final TextStyle? style;

  /// Recibe la posición escrita, o null si está vacía o no es válida.
  final ValueChanged<int?> onChanged;

  /// Aspecto de cada campo, a partir de su etiqueta.
  final InputDecoration Function(String label)? decoration;

  const PositionField({
    super.key,
    required this.unit,
    required this.initialValue,
    required this.label,
    required this.onChanged,
    this.total,
    this.errorText,
    this.autofocus = false,
    this.style,
    this.decoration,
  });

  @override
  State<PositionField> createState() => _PositionFieldState();
}

class _PositionFieldState extends State<PositionField> {
  /// Página o porcentaje; en un audiolibro, las horas.
  late final TextEditingController _main;
  late final TextEditingController _minutes;

  bool get _isTime => widget.unit == ProgressUnit.minutes;

  @override
  void initState() {
    super.initState();
    final value = widget.initialValue;
    _main = TextEditingController(text: value == null ? '' : '${_isTime ? value ~/ 60 : value}');
    _minutes = TextEditingController(text: value == null || !_isTime ? '' : '${value % 60}');
    if (_isTime && widget.autofocus) _selectAll(_main);
  }

  @override
  void dispose() {
    _main.dispose();
    _minutes.dispose();
    super.dispose();
  }

  void _notify() {
    final main = int.tryParse(_main.text);
    if (!_isTime) return widget.onChanged(main);
    final minutes = int.tryParse(_minutes.text);
    widget.onChanged(main == null && minutes == null ? null : (main ?? 0) * 60 + (minutes ?? 0));
  }

  InputDecoration _decoration(String label) {
    final custom = widget.decoration?.call(label);
    if (custom != null) return custom;
    if (!_isTime) return InputDecoration(labelText: label);
    // Dos campos juntos: con marco, para que se vea que son dos
    return InputDecoration(
      labelText: label,
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: context.cs.outline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: context.app.accent, width: 2),
      ),
    );
  }

  /// Horas y minutos se seleccionan al tocarlos: se escribe sin borrar antes.
  void _selectAll(TextEditingController c) =>
      c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);

  Widget _field(TextEditingController controller, InputDecoration decoration, {bool autofocus = false}) => TextField(
        controller: controller,
        autofocus: autofocus,
        keyboardType: TextInputType.number,
        // 6 cifras: de sobra para cualquier libro y sin desbordar el número
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
        onTap: _isTime ? () => _selectAll(controller) : null,
        onChanged: (_) => _notify(),
        style: widget.style,
        decoration: decoration,
      );

  @override
  Widget build(BuildContext context) {
    final hasTotal = (widget.total ?? 0) > 0;
    if (!_isTime) {
      return _field(
        _main,
        _decoration(widget.label).copyWith(
          suffixText: widget.unit == ProgressUnit.percent ? '%' : (hasTotal ? '/ ${widget.total}' : null),
          errorText: widget.errorText,
        ),
        autofocus: widget.autofocus,
      );
    }

    final textTheme = Theme.of(context).textTheme;
    final error = widget.errorText;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.label, style: textTheme.bodyMedium?.copyWith(color: context.cs.onSurfaceVariant)),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(child: _field(_main, _decoration(context.l10n.progressHours), autofocus: widget.autofocus)),
            const SizedBox(width: 12),
            Expanded(child: _field(_minutes, _decoration(context.l10n.progressMinutes))),
          ],
        ),
        if (error != null || hasTotal) ...[
          const SizedBox(height: 6),
          Text(
            error ?? '/ ${widget.unit.short(widget.total!)}',
            style: textTheme.bodySmall?.copyWith(color: error != null ? context.cs.error : context.cs.onSurfaceVariant),
          ),
        ],
      ],
    );
  }
}
