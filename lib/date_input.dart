part of 'main.dart';

DateTime? _invoiceDay(String text) {
  final day = expiryDay(text);
  return day != null && day.year >= 1900 && day.year < 2200 ? day : null;
}

// Localize month and weekday names, but keep the picker's keyboard mode
// consistent with the warehouse form and API in either language.
class _WarehouseCalendar extends GregorianCalendarDelegate {
  const _WarehouseCalendar();

  @override
  String formatCompactDate(DateTime day, MaterialLocalizations localizations) =>
      receiptDay(day);

  @override
  DateTime? parseCompactDate(
    String? inputString,
    MaterialLocalizations localizations,
  ) => expiryDay(inputString ?? '');

  @override
  String dateHelpText(MaterialLocalizations localizations) => 'YYYY-MM-DD';
}

Future<DateTime?> _pickWarehouseDay(
  BuildContext context,
  Workspace w,
  String label,
  String value,
) => showDatePicker(
  context: context,
  calendarDelegate: const _WarehouseCalendar(),
  initialDate: _invoiceDay(value) ?? DateTime.now(),
  firstDate: DateTime(1900),
  lastDate: DateTime(2199, 12, 31),
  helpText: label,
  cancelText: w.t('Cancel', 'Болих'),
  confirmText: w.t('Select', 'Сонгох'),
);

/// Keep the user's partial input intact while an invoice draft is being edited.
/// A calendar selection and a typed date both update the same draft field.
class _DateInput extends StatefulWidget {
  const _DateInput({
    required this.w,
    required this.inputKey,
    required this.label,
    required this.value,
    required this.onChanged,
    this.optional = false,
    this.enabled = true,
  });

  final Workspace w;
  final Key inputKey;
  final String label, value;
  final ValueChanged<String> onChanged;
  final bool optional, enabled;

  @override
  State<_DateInput> createState() => _DateInputState();
}

class _DateInputState extends State<_DateInput> {
  late final controller = TextEditingController(text: widget.value);

  @override
  void didUpdateWidget(_DateInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.value != widget.value ||
            oldWidget.inputKey != widget.inputKey) &&
        controller.text != widget.value) {
      controller.text = widget.value;
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void replace(String text) {
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    widget.onChanged(text);
  }

  Future<void> choose() async {
    final day = await _pickWarehouseDay(
      context,
      widget.w,
      widget.label,
      controller.text,
    );
    if (mounted && widget.enabled && day != null) replace(receiptDay(day));
  }

  @override
  Widget build(BuildContext context) {
    Widget action(IconData icon, String tooltip, VoidCallback callback) =>
        IconButton(
          icon: Icon(icon, size: 19),
          tooltip: tooltip,
          onPressed: widget.enabled ? callback : null,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 36, height: 40),
        );
    return TextFormField(
      key: widget.inputKey,
      controller: controller,
      enabled: widget.enabled,
      keyboardType: TextInputType.datetime,
      style: txt(13),
      onChanged: widget.onChanged,
      decoration: InputDecoration(
        labelText: widget.label,
        isDense: true,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        hintText: 'YYYY-MM-DD',
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 15,
        ),
        suffixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.optional)
              action(
                Icons.close_rounded,
                widget.w.t('Clear date', 'Огноо арилгах'),
                () => replace(''),
              ),
            action(
              Icons.calendar_month_outlined,
              widget.w.t('Choose date', 'Огноо сонгох'),
              choose,
            ),
          ],
        ),
      ),
    );
  }
}
