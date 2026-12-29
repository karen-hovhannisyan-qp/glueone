import 'dart:io';

import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';

enum ExportFormat {
  csv('zip', 'application/zip'),
  json('json', 'application/json');

  const ExportFormat(this.extension, this.mimeType);
  final String extension;
  final String mimeType;
}

/// "Download my data": what the server stores about the signed-in person, saved to a folder they choose. The file
/// holds health data, so the app's own temporary copy is deleted as soon as it isn't needed.
class DataExport {
  static const _folder = 'data_export';

  static Future<File> download(GluApi api, ExportFormat format, [Directory? temp]) async {
    final root = temp ?? await getTemporaryDirectory();
    final dir = await Directory('${root.path}/$_folder').create(recursive: true);
    final day = DateTime.now().toIso8601String().substring(0, 10);
    final file = File('${dir.path}/glu-one-data-$day.${format.extension}');
    await api.download('/me/export', file, query: {'format': format.name});
    return file;
  }

  /// Opens the system's save window. False when the person closed it without saving.
  static Future<bool> save(File file, ExportFormat format) async {
    final path = await FlutterFileDialog.saveFile(
      params: SaveFileDialogParams(sourceFilePath: file.path, mimeTypesFilter: [format.mimeType]),
    );
    return path != null;
  }

  static Future<void> discard(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // cleanUp removes it at the next start.
    }
  }

  /// At app start: removes files left behind when the app was closed during a download.
  static Future<void> cleanUp([Directory? temp]) async {
    try {
      final dir = Directory('${(temp ?? await getTemporaryDirectory()).path}/$_folder');
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {
      // Tried again at the next start.
    }
  }
}
