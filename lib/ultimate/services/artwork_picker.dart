import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as path;

import '../data/ultimate_database.dart';

/// Picks files through the iOS document picker, as the rest of the app does.
class ArtworkPicker {
  ArtworkPicker._();

  static const Set<String> images = {'png', 'jpg', 'jpeg'};

  static Future<({File file, String name})?> file(String title) async {
    final picked = await FilePicker.pickFiles(
      dialogTitle: title,
      allowMultiple: false,
      type: FileType.any,
    );
    if (picked == null || picked.files.isEmpty) return null;
    final selected = picked.files.single;
    final location = selected.path;
    if (location == null) {
      throw const FormatException('This file could not be read.');
    }
    return (file: File(location), name: selected.name);
  }

  /// Copies an image into `ultimate/artwork`; returns its stored name.
  static Future<String?> pick(String owner, String role) async {
    final picked = await file('Choose an image');
    if (picked == null) return null;
    final extension = path
        .extension(picked.name)
        .replaceFirst('.', '')
        .toLowerCase();
    if (!images.contains(extension)) {
      throw const FormatException('Choose a PNG or JPEG image.');
    }
    if (await picked.file.length() > 25 * 1024 * 1024) {
      throw const FormatException('Choose an image smaller than 25 MB.');
    }
    final directory = await UltimateDatabase.subdirectory('artwork');
    final stamp = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
    final name = '$owner-$role-$stamp.$extension';
    await picked.file.copy(path.join(directory.path, name));
    return name;
  }
}
