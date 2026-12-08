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

// The sésame relay's app interface (sésame docs/protokoll.md, "Schnittstelle
// für die Passbubble-App"). No sésame session: the request id is enough to
// read, filling needs a passkey assertion over fill/v1.

import 'dart:convert';

import 'package:dio/dio.dart';

import 'sesame_passkey.dart';
import 'sesame_probe.dart' show sesameBaseUrl;

class SesameTarget {
  const SesameTarget({
    required this.name,
    required this.host,
    required this.publicKey,
    required this.fingerprint,
    required this.decidedAt,
    required this.passbubble,
  });
  final String name;
  final String host;
  final String publicKey; // base64url, 32 bytes
  final String fingerprint;
  final DateTime? decidedAt;
  final bool passbubble;

  factory SesameTarget.fromJson(Map<String, dynamic> j) => SesameTarget(
        name: j['name'] as String,
        host: j['host'] as String,
        publicKey: j['public_key'] as String,
        fingerprint: j['fingerprint'] as String,
        decidedAt: j['decided_at'] == null ? null : DateTime.tryParse(j['decided_at'] as String),
        passbubble: j['passbubble'] == true,
      );
}

class SesameFieldRef {
  const SesameFieldRef({required this.id, required this.key, required this.title, required this.entry, required this.field});
  final String id;
  final String key;
  final String title;
  final String entry;
  final String field;

  factory SesameFieldRef.fromJson(Map<String, dynamic> j) => SesameFieldRef(
        id: j['id'] as String,
        key: j['key'] as String,
        title: j['title'] as String,
        entry: j['entry'] as String,
        field: j['field'] as String,
      );
}

class SesameAppRequest {
  const SesameAppRequest({
    required this.id,
    required this.title,
    required this.description,
    required this.status,
    required this.expiresAt,
    required this.target,
    required this.fields,
  });
  final String id;
  final String title;
  final String description;
  final String status; // open | filled | fetched | expired | cancelled
  final DateTime expiresAt;
  final SesameTarget target;
  final List<SesameFieldRef> fields;

  bool isOpen(DateTime now) => status == 'open' && now.isBefore(expiresAt);

  factory SesameAppRequest.fromJson(Map<String, dynamic> j) => SesameAppRequest(
        id: j['id'] as String,
        title: j['title'] as String,
        description: (j['description'] as String?) ?? '',
        status: j['status'] as String,
        expiresAt: DateTime.parse(j['expires_at'] as String),
        target: SesameTarget.fromJson(j['target'] as Map<String, dynamic>),
        fields: [for (final f in j['fields'] as List) SesameFieldRef.fromJson(f as Map<String, dynamic>)],
      );
}

/// One sealed field as the relay takes it.
class SealedField {
  const SealedField({required this.id, required this.enc, required this.ct, required this.entryId});
  final String id;
  final String enc; // base64url
  final String ct; // base64url
  final String entryId;

  Map<String, String> toJson() => {'id': id, 'enc': enc, 'ct': ct, 'entry_id': entryId};
}

class SesameApiException implements Exception {
  const SesameApiException(this.status, this.message);
  final int? status;
  final String message;
  @override
  String toString() => message;
}

class SesameApi {
  SesameApi({String baseUrl = sesameBaseUrl, Dio? dio})
      : base = baseUrl.replaceAll(RegExp(r'/+$'), ''),
        _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 20),
              validateStatus: (_) => true,
              followRedirects: false,
              responseType: ResponseType.plain,
            ));

  final String base;
  final Dio _dio;

  /// The relay's RP ID, the host of its address.
  String get rpId => Uri.parse(base).host;

  /// sésame rejects writes whose Origin is not its own.
  Map<String, String> get _headers => {'Origin': Uri.parse(base).origin, 'Content-Type': 'application/json'};

  /// The sésame page for this request (type it yourself, or discard it).
  String pageUrl(String id) => '$base/eingabe/$id';

  Future<SesameAppRequest> request(String id) async {
    final r = await _dio.get<String>('$base/api/app/secrets/$id');
    if (r.statusCode != 200) throw _error(r);
    return SesameAppRequest.fromJson(jsonDecode(r.data!) as Map<String, dynamic>);
  }

  Future<void> fill(String id, List<SealedField> fields, SesameAssertion assertion) async {
    final r = await _dio.post<String>(
      '$base/api/app/secrets/$id/fill',
      data: jsonEncode({
        'fields': [for (final f in fields) f.toJson()],
        'assertion': assertion.toWebAuthnJson(),
      }),
      options: Options(headers: _headers),
    );
    if (r.statusCode != 200) throw _error(r);
  }

  SesameApiException _error(Response<String> r) {
    var msg = 'sésame answered ${r.statusCode}';
    try {
      final e = (jsonDecode(r.data ?? '') as Map)['error'];
      if (e is String && e.isNotEmpty) msg = e;
    } catch (_) {}
    return SesameApiException(r.statusCode, msg);
  }
}
