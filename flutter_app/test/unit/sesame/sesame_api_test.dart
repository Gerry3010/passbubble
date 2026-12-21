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

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:passbubble/core/sesame/sesame_api.dart';
import 'package:passbubble/core/sesame/sesame_passkey.dart';

/// Records the requests and answers each with [status] and [body].
class _Recorder implements HttpClientAdapter {
  _Recorder(this.status, this.body);
  final int status;
  final String body;
  final requests = <({String method, String path, Map<String, dynamic> json})>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream,
      Future<void>? cancelFuture) async {
    final raw = requestStream == null
        ? ''
        : utf8.decode(await requestStream.expand((c) => c).toList());
    requests.add((
      method: options.method,
      path: options.uri.path,
      json: raw.isEmpty ? const {} : jsonDecode(raw) as Map<String, dynamic>,
    ));
    return ResponseBody.fromString(body, status, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

SesameApi _api(_Recorder rec) {
  final dio = Dio(BaseOptions(validateStatus: (_) => true, responseType: ResponseType.plain))
    ..httpClientAdapter = rec;
  return SesameApi(baseUrl: 'https://sesame.example', dio: dio);
}

void main() {
  const assertion = SesameAssertion(
      credentialId: 'Y3JlZA', clientDataJSON: 'Y2Q', authenticatorData: 'YWQ', signature: 'c2ln',
      userHandle: 'dWg');
  const field = SealedField(
      id: 'f1', enc: 'ZW5j', ct: 'Y3Q', entryId: '0b8f9c2e-7a1d-4c3b-9e6f-1a2b3c4d5e6f');

  // The relay decodes the body with DisallowUnknownFields: any other key is
  // "Ungültige Anfrage" (seen on the iPhone with the WebAuthn shape).
  test('fill sends exactly the keys the relay knows', () async {
    final rec = _Recorder(200, '{"ok":true,"keep_s":600}');
    await _api(rec).fill('req-1', [field], assertion);

    final r = rec.requests.single;
    expect(r.method, 'POST');
    expect(r.path, '/api/app/secrets/req-1/fill');
    expect(r.json.keys.toSet(), {'fields', 'assertion'});
    expect((r.json['fields'] as List).single, {
      'id': 'f1',
      'enc': 'ZW5j',
      'ct': 'Y3Q',
      'entry_id': '0b8f9c2e-7a1d-4c3b-9e6f-1a2b3c4d5e6f',
    });
    expect(r.json['assertion'], {
      'credential_id': 'Y3JlZA',
      'authenticator_data': 'YWQ',
      'client_data_json': 'Y2Q',
      'signature': 'c2ln',
      'user_handle': 'dWg',
    });
  });

  test("a refused fill reports the relay's message", () async {
    final rec = _Recorder(400, '{"error":"Ungültige Anfrage"}');
    await expectLater(
      _api(rec).fill('req-1', [field], assertion),
      throwsA(isA<SesameApiException>().having((e) => e.message, 'message', 'Ungültige Anfrage')),
    );
  });
}
