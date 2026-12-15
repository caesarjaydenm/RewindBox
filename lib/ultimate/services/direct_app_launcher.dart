import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:neostation/services/logger_service.dart';
import 'package:package_info_plus/package_info_plus.dart';

typedef _Id = Pointer<Void>;

/// Opens an installed app by its bundle identifier.
///
/// iOS has no public call for this. `LSApplicationWorkspace` is a private
/// system class: acceptable in a sideloaded app, never in the App Store, and
/// iOS may refuse it. Every step is checked, and callers must confirm that
/// RewindBox really left the foreground before trusting the answer.
class DirectAppLauncher {
  DirectAppLauncher._();

  static const List<String> _ownIds = [
    'com.rewindbox.ultimate.test',
    'com.neogamelab.neostation',
  ];

  /// [bundleId], and the form sideloading tools give it: they append the
  /// developer team, the same one as in RewindBox's own identifier.
  static List<String> candidates(String bundleId, String ownId) {
    final id = bundleId.trim();
    if (id.isEmpty) return const [];
    for (final original in _ownIds) {
      if (ownId.startsWith('$original.')) {
        return [id, '$id${ownId.substring(original.length)}'];
      }
    }
    return [id];
  }

  static Future<bool> open(String bundleId) async {
    if (!Platform.isIOS) return false;
    try {
      final own = (await PackageInfo.fromPlatform()).packageName;
      for (final id in candidates(bundleId, own)) {
        if (_open(id)) return true;
      }
    } catch (error) {
      LoggerService.instance.w('Ultimate: direct opening unavailable: $error');
    }
    return false;
  }

  static bool _open(String bundleId) {
    final lib = DynamicLibrary.process();
    final malloc = lib
        .lookupFunction<
          Pointer<Uint8> Function(Size),
          Pointer<Uint8> Function(int)
        >('malloc');
    final free = lib
        .lookupFunction<
          Void Function(Pointer<Uint8>),
          void Function(Pointer<Uint8>)
        >('free');
    final getClass = lib
        .lookupFunction<
          _Id Function(Pointer<Uint8>),
          _Id Function(Pointer<Uint8>)
        >('objc_getClass');
    final selector = lib
        .lookupFunction<
          _Id Function(Pointer<Uint8>),
          _Id Function(Pointer<Uint8>)
        >('sel_registerName');
    final send = lib
        .lookupFunction<_Id Function(_Id, _Id), _Id Function(_Id, _Id)>(
          'objc_msgSend',
        );
    final sendText = lib
        .lookupFunction<
          _Id Function(_Id, _Id, Pointer<Uint8>),
          _Id Function(_Id, _Id, Pointer<Uint8>)
        >('objc_msgSend');
    final ask = lib
        .lookupFunction<
          Bool Function(_Id, _Id, _Id),
          bool Function(_Id, _Id, _Id)
        >('objc_msgSend');

    T withText<T>(String text, T Function(Pointer<Uint8>) use) {
      final bytes = utf8.encode(text);
      final memory = malloc(bytes.length + 1);
      if (memory == nullptr) throw StateError('No memory.');
      try {
        memory.asTypedList(bytes.length + 1)
          ..setAll(0, bytes)
          ..[bytes.length] = 0;
        return use(memory);
      } finally {
        free(memory);
      }
    }

    final workspaceClass = withText('LSApplicationWorkspace', getClass);
    final stringClass = withText('NSString', getClass);
    if (workspaceClass == nullptr || stringClass == nullptr) return false;
    final responds = withText('respondsToSelector:', selector);
    final shared = withText('defaultWorkspace', selector);
    if (!ask(workspaceClass, responds, shared)) return false;
    final workspace = send(workspaceClass, shared);
    if (workspace == nullptr) return false;
    final open = withText('openApplicationWithBundleID:', selector);
    if (!ask(workspace, responds, open)) return false;
    final make = withText('stringWithUTF8String:', selector);
    final name = withText(
      bundleId,
      (text) => sendText(stringClass, make, text),
    );
    return name != nullptr && ask(workspace, open, name);
  }
}
