import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../../cloud/api.dart';
import '../../../cloud/data_export.dart';
import '../../widgets/cloud_widgets.dart';
import '../../widgets/common.dart';

/// Lets the person choose a format, downloads the file and opens the system's save window.
class ExportSheet extends StatefulWidget {
  const ExportSheet({super.key, this.download = DataExport.download, this.save = DataExport.save, this.discard = DataExport.discard});

  final Future<File> Function(GluApi api, ExportFormat format) download;
  final Future<bool> Function(File file, ExportFormat format) save;
  final Future<void> Function(File file) discard;

  static Future<void> show(
    BuildContext context, {
    Future<File> Function(GluApi api, ExportFormat format) download = DataExport.download,
    Future<bool> Function(File file, ExportFormat format) save = DataExport.save,
    Future<void> Function(File file) discard = DataExport.discard,
  }) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        enableDrag: false, // a drag would close the sheet even while PopScope forbids it
        builder: (_) => ExportSheet(download: download, save: save, discard: discard),
      );

  @override
  State<ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<ExportSheet> {
  /// Kept while the sheet is open, so that closing the save window by mistake doesn't cost another download: the
  /// server allows only a few an hour.
  final _files = <ExportFormat, File>{};
  File? _saving;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final file in _files.values) {
      if (file != _saving) unawaited(widget.discard(file)); // _run deletes the one still being copied
    }
    super.dispose();
  }

  Future<void> _run(ExportFormat format) async {
    final s = context.s;
    final api = context.app.account.api;
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    var saved = false;
    try {
      final file = _files[format] ?? await widget.download(api, format);
      if (!mounted) return await widget.discard(file);
      _files[format] = file;
      _saving = file;
      // On iPhone, swiping the save window away may never be reported, so the sheet must not wait for an answer.
      setState(() => _busy = false);
      try {
        saved = await widget.save(file, format);
      } finally {
        _saving = null;
        if (!mounted) unawaited(widget.discard(file));
      }
    } catch (e) {
      error = cloudError(s, e);
    }
    if (saved) messenger.showSnackBar(SnackBar(content: Text(s.t('acc_export_saved'))));
    if (!mounted) return;
    if (saved) {
      // Not when the sheet is already closing: that would close the screen below it.
      if (ModalRoute.of(context)?.isCurrent ?? false) Navigator.of(context).pop();
      return;
    }
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    // Closing the sheet during a download would throw the file away.
    return PopScope(
      canPop: !_busy,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.t('acc_export'), style: context.text.titleLarge),
                const SizedBox(height: 8),
                Text(s.t('acc_export_warning'), style: context.text.bodyMedium?.copyWith(color: context.c.inkSoft)),
              ]),
            ),
            for (final (format, icon) in [(ExportFormat.csv, Icons.table_chart_outlined), (ExportFormat.json, Icons.data_object)])
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                enabled: !_busy,
                leading: Icon(icon),
                title: Text(s.t('acc_export_${format.name}')),
                subtitle: Text(s.t('acc_export_${format.name}_body')),
                onTap: () => _run(format),
              ),
            if (_busy)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                child: Row(children: [
                  const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 12),
                  Expanded(child: Text(s.t('acc_export_busy'))),
                ]),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                child: Text(_error!, style: TextStyle(color: context.c.lowText)),
              ),
          ]),
        ),
      ),
    );
  }
}
