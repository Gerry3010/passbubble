// Copyright (C) 2026 Gerald Hofbauer <info@geraldhofbauer.net>
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as
// published by the Free Software Foundation, either version 3 of the
// License, or (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU Affero General Public License for more details.
//
// You should have received a copy of the GNU Affero General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/>.

// Feasibility probe: can a passkey assertion made *inside this app* pass the
// sésame relay's WebAuthn checks (origin, RP ID, user verification)? It runs
// sésame's ordinary passkey login (begin → native assertion → finish). A 200
// from finish answers "yes". Debug builds only; the real approval flow comes
// later (sésame docs/draft-passbubble.md, variant A).

import 'dart:convert';

import 'package:dio/dio.dart';

import 'sesame_passkey.dart';

/// Default sésame relay.
const sesameBaseUrl = 'https://sesame.geraldhofbauer.net';

/// Challenge and RP ID from the JSON that `POST /api/auth/login/begin` returns
/// (go-webauthn `CredentialAssertion`: `{"publicKey": {"challenge": …}}`).
({String challenge, String rpId}) parseBeginOptions(Object? json) {
  if (json is! Map) throw const FormatException('begin: not an object');
  final pk = json['publicKey'];
  if (pk is! Map) throw const FormatException('begin: publicKey missing');
  final challenge = pk['challenge'];
  final rpId = pk['rpId'];
  if (challenge is! String || challenge.isEmpty) {
    throw const FormatException('begin: challenge missing');
  }
  if (rpId is! String || rpId.isEmpty) {
    throw const FormatException('begin: rpId missing');
  }
  return (challenge: challenge, rpId: rpId);
}

/// The `name=value` part of the ceremony cookie, which finish must send back.
/// Dio does not keep cookies on its own.
String? ceremonyCookie(List<String>? setCookie, {String name = 'sesame_ceremony'}) {
  for (final header in setCookie ?? const <String>[]) {
    final pair = header.split(';').first.trim();
    if (pair.startsWith('$name=') && pair.length > name.length + 1) return pair;
  }
  return null;
}

/// Decodes base64url without padding, as WebAuthn uses it.
List<int> b64urlDecode(String s) {
  final pad = (4 - s.length % 4) % 4;
  return base64Url.decode(s + '=' * pad);
}

/// The parts of clientDataJSON that decide whether the relay accepts it.
({String? type, String? origin, bool? crossOrigin}) readClientData(String b64url) {
  final m = jsonDecode(utf8.decode(b64urlDecode(b64url)));
  if (m is! Map) throw const FormatException('clientDataJSON: not an object');
  return (
    type: m['type'] as String?,
    origin: m['origin'] as String?,
    crossOrigin: m['crossOrigin'] as bool?,
  );
}

/// One line of probe output. Never contains a signature or a cookie value.
class ProbeStep {
  const ProbeStep(this.label, this.ok, this.detail);
  final String label;
  final bool ok;
  final String detail;
}

class SesameProbe {
  SesameProbe({String baseUrl = sesameBaseUrl, Dio? dio, SesamePasskey passkey = const SesamePasskey()})
      : _base = baseUrl.replaceAll(RegExp(r'/+$'), ''),
        _passkey = passkey,
        _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 20),
              validateStatus: (_) => true,
              followRedirects: false,
              responseType: ResponseType.plain,
            ));

  final String _base;
  final Dio _dio;
  final SesamePasskey _passkey;

  /// sésame rejects state-changing requests whose Origin is not its own;
  /// a native client has to send it explicitly.
  Map<String, String> get _headers => {
        'Origin': Uri.parse(_base).origin,
        'Content-Type': 'application/json',
      };

  Future<List<ProbeStep>> run() async {
    final steps = <ProbeStep>[];
    try {
      final assoc = await _dio.get<String>('$_base/.well-known/apple-app-site-association');
      steps.add(ProbeStep(
        'association file',
        assoc.statusCode == 200,
        '${assoc.statusCode} ${assoc.data ?? ''}'.trim(),
      ));

      final begin = await _dio.post<String>('$_base/api/auth/login/begin', options: Options(headers: _headers));
      if (begin.statusCode != 200) {
        steps.add(ProbeStep('login/begin', false, '${begin.statusCode} ${begin.data ?? ''}'));
        return steps;
      }
      final opts = parseBeginOptions(jsonDecode(begin.data ?? ''));
      final cookie = ceremonyCookie(begin.headers.map['set-cookie']);
      steps.add(ProbeStep(
        'login/begin',
        cookie != null,
        'rpId ${opts.rpId}, ceremony cookie ${cookie == null ? 'MISSING' : 'present'}',
      ));
      if (cookie == null) return steps;

      final SesameAssertion a;
      try {
        a = await _passkey.getAssertion(rpId: opts.rpId, challenge: opts.challenge);
      } on SesamePasskeyException catch (e) {
        steps.add(ProbeStep('native assertion', false, e.toString()));
        return steps;
      }
      final cd = readClientData(a.clientDataJSON);
      steps.add(ProbeStep(
        'native assertion',
        true,
        'type ${cd.type}, origin ${cd.origin}, crossOrigin ${cd.crossOrigin}, '
            'userHandle ${a.userHandle == null ? 'MISSING' : 'present'}',
      ));

      final finish = await _dio.post<String>(
        '$_base/api/auth/login/finish',
        data: jsonEncode(a.toWebAuthnJson()),
        options: Options(headers: {..._headers, 'Cookie': cookie}),
      );
      steps.add(ProbeStep(
        'login/finish',
        finish.statusCode == 200,
        finish.statusCode == 200 ? '200, relay accepted the assertion' : '${finish.statusCode} ${finish.data ?? ''}',
      ));
    } catch (e) {
      steps.add(ProbeStep('error', false, e.toString()));
    }
    return steps;
  }
}
