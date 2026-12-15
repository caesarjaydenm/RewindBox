import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neostation/ultimate/services/pc_helper.dart';

String _sign(String code, String text) =>
    Hmac(sha256, ascii.encode(code)).convert(ascii.encode(text)).toString();

void main() {
  const code = 'ABCDEFGH2345';

  test('codes, game numbers and addresses', () {
    expect(PcHelperClient.normalize('abcd-efgh 2345'), code);
    expect(PcHelperClient.isCode('abcd-efgh-2345'), isTrue);
    expect(PcHelperClient.isCode('abcd-efgh-234'), isFalse);
    expect(PcHelperClient.isCode('ABCDEFGH2340'), isFalse);
    expect(PcHelperClient.isGameId('1551360'), isTrue);
    for (final id in ['', '0', '-1', '1 2', '1/quit', 'abc']) {
      expect(PcHelperClient.isGameId(id), isFalse, reason: id);
    }
    expect(PcHelper.isPrivate('192.168.1.9'), isTrue);
    expect(PcHelper.isPrivate('172.32.0.1'), isFalse);
    expect(PcHelper.isPrivate('8.8.8.8'), isFalse);
    final hosts = PcHelper.neighbours('192.168.1.9');
    expect(hosts, hasLength(253));
    expect(hosts, isNot(contains('192.168.1.9')));
  });

  test('a device without the code is not trusted', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      final mine = request.uri.queryParameters['n'];
      request.response
        ..write(
          jsonEncode({
            'app': 'rewindbox-helper',
            'name': 'PC',
            'nonce': 'aa',
            'proof': _sign(code, 'hello|$mine|aa'),
          }),
        )
        ..close();
    });
    final right = PcHelperClient(code, port: server.port);
    final wrong = PcHelperClient('ABCDEFGH2346', port: server.port);
    expect((await right.hello('127.0.0.1'))!.trusted, isTrue);
    expect((await wrong.hello('127.0.0.1'))!.trusted, isFalse);
  });

  // Set by the Windows job of the workflow, with the real helper running.
  final liveCode = Platform.environment['HELPER_CODE'];
  test(
    'the real helper: pairing, launch, replay and refusals',
    () async {
      final port = int.parse(Platform.environment['HELPER_PORT']!);
      const host = '127.0.0.1';
      final phone = PcHelperClient(liveCode!, port: port);
      final hello = (await phone.hello(host))!;
      expect(hello.trusted, isTrue);
      expect(hello.name, isNotEmpty);
      expect(
        await phone.launch(host, hello.nonce, '1551360'),
        PcLaunchResult.running,
      );
      // The same signed request again.
      await expectLater(
        phone.launch(host, hello.nonce, '1551360'),
        throwsFormatException,
      );

      final stranger = PcHelperClient(code, port: port);
      final other = (await stranger.hello(host))!;
      expect(other.trusted, isFalse);
      await expectLater(
        stranger.launch(host, other.nonce, '1551360'),
        throwsFormatException,
      );

      // A correct signature does not make another kind of request valid.
      final again = (await phone.hello(host))!;
      await expectLater(
        phone.launch(host, again.nonce, '1/../quit'),
        throwsFormatException,
      );
    },
    skip: liveCode == null ? 'Needs the helper on Windows.' : null,
  );
}
