import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/journal.dart';
import '../widgets/common.dart';
import 'meals_screen.dart';

/// Bottom sheet to log a meal, an activity or a note.
class AddEntrySheet extends StatefulWidget {
  const AddEntrySheet({super.key, required this.kind});
  final EntryKind kind;

  static Future<void> show(BuildContext context, EntryKind kind) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => AddEntrySheet(kind: kind),
      );

  @override
  State<AddEntrySheet> createState() => _AddEntrySheetState();
}

class _AddEntrySheetState extends State<AddEntrySheet> {
  late DateTime _time = DateTime.now();
  late MealType _type = _guessType(_time);
  final _title = TextEditingController();
  final _carbs = TextEditingController();
  final _minutes = TextEditingController(text: '20');
  final _note = TextEditingController();

  static MealType _guessType(DateTime t) {
    if (t.hour >= 5 && t.hour < 11) return MealType.breakfast;
    if (t.hour >= 11 && t.hour < 17) return MealType.lunch;
    if (t.hour >= 17 && t.hour < 23) return MealType.dinner;
    return MealType.snack;
  }

  @override
  void dispose() {
    _title.dispose();
    _carbs.dispose();
    _minutes.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_time));
    if (t == null) return;
    final now = DateTime.now();
    var picked = DateTime(_time.year, _time.month, _time.day, t.hour, t.minute);
    if (picked.isAfter(now)) picked = picked.subtract(const Duration(days: 1));
    setState(() => _time = picked);
  }

  Future<void> _save() async {
    final e = JournalEntry(
      id: JournalStore.newId(),
      kind: widget.kind,
      time: _time,
      title: _title.text.trim(),
      mealType: widget.kind == EntryKind.meal ? _type : null,
      carbs: widget.kind == EntryKind.meal ? int.tryParse(_carbs.text) : null,
      minutes: widget.kind == EntryKind.activity ? int.tryParse(_minutes.text) : null,
      note: _note.text.trim(),
    );
    await context.app.journal.add(e);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final titleKey = switch (widget.kind) { EntryKind.meal => 'log_meal', EntryKind.activity => 'log_activity', EntryKind.note => 'log_note' };
    final hintKey = switch (widget.kind) { EntryKind.meal => 'meal_hint', EntryKind.activity => 'activity_hint', EntryKind.note => 'note_hint' };
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(s.t(titleKey), style: context.text.headlineSmall),
        const SizedBox(height: 16),
        if (widget.kind == EntryKind.meal) ...[
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final t in MealType.values)
              ChoiceChip(label: Text(s.t(mealTypeKey(t))), selected: _type == t, onSelected: (_) => setState(() => _type = t)),
          ]),
          const SizedBox(height: 14),
        ],
        if (widget.kind != EntryKind.note)
          TextField(controller: _title, textCapitalization: TextCapitalization.sentences, decoration: InputDecoration(labelText: s.t(hintKey))),
        if (widget.kind == EntryKind.meal) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _carbs,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(labelText: s.t('carbs_optional'), suffixText: s.t('grams')),
          ),
        ],
        if (widget.kind == EntryKind.activity) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _minutes,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(labelText: s.t('duration'), suffixText: s.t('min_short')),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _note,
          maxLines: widget.kind == EntryKind.note ? 4 : 2,
          minLines: 1,
          decoration: InputDecoration(labelText: widget.kind == EntryKind.note ? s.t('note_hint') : s.t('note_optional')),
        ),
        const SizedBox(height: 12),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.schedule),
          title: Text(s.t('time')),
          trailing: Text(context.fmt.time(_time), style: context.text.titleMedium),
          onTap: _pickTime,
        ),
        const SizedBox(height: 8),
        FilledButton(onPressed: _save, child: Text(s.t('save'))),
      ]),
    );
  }
}
