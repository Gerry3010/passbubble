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

// The web build has no dart:ffi: no security keys there.

import 'dart:typed_data';

import 'security_key.dart';

SecurityKeyBackend createSecurityKeyBackend() => const _Unavailable();

class _Unavailable implements SecurityKeyBackend {
  const _Unavailable();

  @override
  bool get isAvailable => false;

  @override
  Future<SecurityKeyEnrollment> enroll({required Uint8List salt, String? pin}) =>
      Future.error(const SecurityKeyException(SecurityKeyError.noDevice));

  @override
  Future<SecurityKeyAssertion> secret({
    required List<Uint8List> credentialIds,
    required Uint8List salt,
    String? pin,
  }) =>
      Future.error(const SecurityKeyException(SecurityKeyError.noDevice));
}
