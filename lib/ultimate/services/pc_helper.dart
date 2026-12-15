import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../data/external_game.dart';
import '../data/game_ref.dart';
import '../data/ultimate_database.dart';

/// What the helper on the gaming PC (`tools/pc-helper`) answered.
enum PcLaunchResult {
  /// Steam reports the game as running.
  running,

  /// Steam was told to start it, but has not reported it yet: an update, a
  /// launch question on the PC, or a slow start.
  asked,
}

/// Talks to the helper. The pairing code signs a challenge that is valid once
/// and is never sent. The helper proves that it knows the code as well, so
/// another device on the network cannot pass for the PC.
class PcHelperClient {
  PcHelperClient(String code, {this.port = defaultPort})
    : code = normalize(code);

  static const int defaultPort = 48710;
  static const Duration _short = Duration(seconds: 3);

  final String code;
  final int port;

  static String normalize(String code) =>
      code.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');

  static bool isCode(String code) =>
      RegExp(r'^[A-HJ-NP-Z2-9]{12}$').hasMatch(normalize(code));

  /// Steam App IDs, and the longer numbers of games added to Steam.
  static bool isGameId(String id) => RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(id);

  String _sign(String message) =>
      Hmac(sha256, ascii.encode(code)).convert(ascii.encode(message)).toString();

  Future<(int, Map<String, dynamic>)> _ask(
    String method,
    String host,
    String path,
    Map<String, String> query,
    Duration limit,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = _short
      ..findProxy = (_) => 'DIRECT';
    try {
      return await () async {
        final request = await client.openUrl(
          method,
          Uri(
            scheme: 'http',
            host: host,
            port: port,
            path: path,
            queryParameters: query,
          ),
        );
        request.followRedirects = false;
        final response = await request.close();
        final bytes = <int>[];
        await for (final part in response) {
          bytes.addAll(part);
          if (bytes.length > 4096) throw const FormatException('Not a helper.');
        }
        final json = jsonDecode(utf8.decode(bytes));
        if (json is! Map<String, dynamic>) {
          throw const FormatException('Not a helper.');
        }
        return (response.statusCode, json);
      }().timeout(limit);
    } finally {
      client.close(force: true);
    }
  }

  /// The helper at [host]; null when something else answers. [trusted] is
  /// false when it has another pairing code.
  Future<({String name, String nonce, bool trusted})?> hello(
    String host,
  ) async {
    final random = Random.secure();
    final mine = [
      for (var i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    try {
      final (status, json) = await _ask('GET', host, '/hello', {
        'n': mine,
      }, _short);
      if (status != 200 || json['app'] != 'rewindbox-helper') return null;
      final nonce = '${json['nonce']}';
      return (
        name: '${json['name']}',
        nonce: nonce,
        trusted: json['proof'] == _sign('hello|$mine|$nonce'),
      );
    } on Exception {
      return null;
    }
  }

  Future<PcLaunchResult> launch(String host, String nonce, String id) async {
    final (status, json) = await _ask('POST', host, '/launch', {
      'id': id,
      'n': nonce,
      's': _sign('launch|$nonce|$id'),
    }, const Duration(seconds: 18));
    return switch ((status, json['error'])) {
      (200, _) when json['running'] == true => PcLaunchResult.running,
      (200, _) => PcLaunchResult.asked,
      (403, _) => throw const FormatException(
        'The PC refused the pairing code. Pair it again in the settings.',
      ),
      (_, 'steam') => throw const FormatException(
        'Steam was not found on the PC.',
      ),
      _ => throw const FormatException('The PC could not start Steam.'),
    };
  }
}

/// The paired gaming PC.
class PcHelper {
  PcHelper._();

  static const _storage = FlutterSecureStorage();
  static const _codeName = 'ultimate_pc_helper_code';

  /// Empty when no PC is paired.
  static Future<String> pairedName() async =>
      await UltimateDatabase.setting('pc_helper_name') ?? '';

  static Future<void> forget() async {
    await _storage.delete(key: _codeName);
    await UltimateDatabase.saveSetting('pc_helper_name', '');
    await UltimateDatabase.saveSetting('pc_helper_host', '');
  }

  /// Whether launching [game] goes through the PC first.
  static Future<bool> handles(ExternalGame game) async =>
      game.system == ExternalSystems.pc &&
      game.method == LaunchMethod.provider &&
      PcHelperClient.isGameId(game.steamAppId.trim()) &&
      (await pairedName()).isNotEmpty;

  /// Finds the PC that shows [code] and keeps it. Returns its name.
  static Future<String> pair(String code) async {
    if (!PcHelperClient.isCode(code)) {
      throw const FormatException(
        'The code has 12 letters and digits, as shown on the PC.',
      );
    }
    final client = PcHelperClient(code);
    final (:host, :name, nonce: _) = await _find(client, '');
    await _storage.write(key: _codeName, value: client.code);
    await UltimateDatabase.saveSetting('pc_helper_host', host);
    await UltimateDatabase.saveSetting('pc_helper_name', name);
    return name;
  }

  static Future<({String host, String name, String nonce})> _paired(
    PcHelperClient client,
  ) async {
    final known = await UltimateDatabase.setting('pc_helper_host') ?? '';
    final found = await _find(client, known);
    if (found.host != known) {
      await UltimateDatabase.saveSetting('pc_helper_host', found.host);
    }
    return found;
  }

  static Future<PcHelperClient> _client() async {
    final code = await _storage.read(key: _codeName) ?? '';
    if (!PcHelperClient.isCode(code)) {
      throw const FormatException('Pair the PC again in the settings.');
    }
    return PcHelperClient(code);
  }

  static Future<String> test() async => (await _paired(await _client())).name;

  static Future<PcLaunchResult> launch(ExternalGame game) async {
    final client = await _client();
    final found = await _paired(client);
    return client.launch(found.host, found.nonce, game.steamAppId.trim());
  }

  /// Tries the [known] address, then the rest of the Wi-Fi network: the
  /// router may have given the PC another address. iOS allows no broadcast
  /// search without a permission that free Apple accounts cannot have.
  static Future<({String host, String name, String nonce})> _find(
    PcHelperClient client,
    String known,
  ) async {
    var stranger = false;
    Future<({String host, String name, String nonce})?> at(String host) async {
      final hello = await client.hello(host);
      if (hello == null) return null;
      if (hello.trusted) {
        return (host: host, name: hello.name, nonce: hello.nonce);
      }
      stranger = true;
      return null;
    }

    if (known.isNotEmpty) {
      final found = await at(known);
      if (found != null) return found;
    }
    final own = await wifiAddress();
    if (own == null) {
      throw const FormatException('Connect the iPhone to your home Wi-Fi.');
    }
    final hosts = neighbours(own);
    for (var start = 0; start < hosts.length; start += 64) {
      final open = await Future.wait([
        for (final host in hosts.skip(start).take(64))
          Socket.connect(
            host,
            client.port,
            timeout: const Duration(milliseconds: 700),
          ).then<String?>((socket) {
            socket.destroy();
            return host;
          }, onError: (_) => null),
      ]);
      for (final host in open.nonNulls) {
        final found = await at(host);
        if (found != null) return found;
      }
    }
    throw FormatException(
      stranger
          ? 'The PC was found, but it shows another code.'
          : 'The PC did not answer. Is it on, with the helper running, on the '
                'same Wi-Fi? Also check Settings › Privacy & Security › Local '
                'Network on the iPhone.',
    );
  }

  static Future<String?> wifiAddress() async {
    final cards = await NetworkInterface.list(type: InternetAddressType.IPv4);
    // en0 is Wi-Fi on an iPhone. Mobile data and VPNs have other names.
    cards.sort((a, b) => a.name.compareTo(b.name));
    for (final card in cards) {
      if (!card.name.startsWith('en')) continue;
      for (final address in card.addresses) {
        if (isPrivate(address.address)) return address.address;
      }
    }
    return null;
  }

  static bool isPrivate(String address) {
    final parts = address.split('.').map(int.parse).toList();
    return parts[0] == 10 ||
        (parts[0] == 172 && parts[1] >= 16 && parts[1] <= 31) ||
        (parts[0] == 192 && parts[1] == 168);
  }

  /// The other addresses that share the first three numbers.
  static List<String> neighbours(String own) {
    final network = own.substring(0, own.lastIndexOf('.'));
    return [
      for (var i = 1; i < 255; i++)
        if ('$network.$i' != own) '$network.$i',
    ];
  }
}
