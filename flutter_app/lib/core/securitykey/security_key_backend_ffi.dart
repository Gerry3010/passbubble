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

// FIDO2 security keys through the system's libfido2 (dart:ffi). Linux only
// for now; the library comes with the distribution (Arch: libfido2, Debian:
// libfido2-1). Every call blocks until the user confirms on the key, so it
// runs on a separate isolate.

import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'security_key.dart';

SecurityKeyBackend createSecurityKeyBackend() => _Libfido2Backend();

class _Libfido2Backend implements SecurityKeyBackend {
  bool? _available;

  @override
  bool get isAvailable => _available ??= Platform.isLinux && _Fido.open() != null;

  @override
  Future<SecurityKeyEnrollment> enroll({required Uint8List salt, String? pin}) =>
      Isolate.run(() => _signalsBlocked(() => _enroll(salt, pin)));

  @override
  Future<SecurityKeyAssertion> secret({
    required List<Uint8List> credentialIds,
    required Uint8List salt,
    String? pin,
  }) =>
      Isolate.run(() => _signalsBlocked(() => _secret(credentialIds, salt, pin)));
}

/// Runs [body] with every signal blocked on this thread. libfido2 waits for
/// the key in ppoll, and the Dart VM's own signals (the profiler's SIGPROF)
/// would interrupt that wait with EINTR; libfido2 then gives up on CTAP2 and
/// falls back to U2F. All FFI calls in [body] are synchronous, so they stay
/// on this thread; the old mask comes back afterwards.
T _signalsBlocked<T>(T Function() body) {
  final libc = DynamicLibrary.process();
  final fill = libc.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>(
      'sigfillset');
  final mask = libc.lookupFunction<Int32 Function(Int32, Pointer<Void>, Pointer<Void>),
      int Function(int, Pointer<Void>, Pointer<Void>)>('pthread_sigmask');
  const sigBlock = 0, sigSetmask = 2; // Linux values
  const sigsetBytes = 256; // glibc's sigset_t is 128 bytes
  final all = calloc<Uint8>(sigsetBytes).cast<Void>();
  final old = calloc<Uint8>(sigsetBytes).cast<Void>();
  final blocked = fill(all) == 0 && mask(sigBlock, all, old) == 0;
  try {
    return body();
  } finally {
    if (blocked) mask(sigSetmask, old, nullptr);
    calloc.free(all);
    calloc.free(old);
  }
}

// ── Work on the isolate ─────────────────────────────────────────────────────

const _coseEs256 = -7;
const _extHmacSecret = 0x01;
const _optOmit = 0, _optFalse = 1, _optTrue = 2;

const _ok = 0x00;
const _errNoCredentials = 0x2e;

SecurityKeyEnrollment _enroll(Uint8List salt, String? pin) {
  final fido = _Fido.open() ?? (throw const SecurityKeyException(SecurityKeyError.noDevice));
  final devices = fido.devicePaths();
  if (devices.isEmpty) throw const SecurityKeyException(SecurityKeyError.noDevice);
  final (path, name) = devices.first;
  return fido.withDevice(path, (dev) {
    if (!fido.hasUv(dev) && !fido.hasPin(dev)) {
      throw const SecurityKeyException(SecurityKeyError.noUserVerification);
    }
    final useUv = pin == null && fido.hasUv(dev);
    final credentialId = fido.makeCredential(dev, pin: pin, uv: useUv);
    final secret = fido.hmacSecret(dev, [credentialId], salt, pin: pin, uv: useUv);
    if (secret == null) throw const SecurityKeyException(SecurityKeyError.noHmacSecret);
    return SecurityKeyEnrollment(credentialId, secret.secret, name);
  });
}

SecurityKeyAssertion _secret(List<Uint8List> credentialIds, Uint8List salt, String? pin) {
  final fido = _Fido.open() ?? (throw const SecurityKeyException(SecurityKeyError.noDevice));
  final devices = fido.devicePaths();
  if (devices.isEmpty) throw const SecurityKeyException(SecurityKeyError.noDevice);
  SecurityKeyException? last;
  for (final (path, _) in devices) {
    try {
      final result = fido.withDevice(path, (dev) {
        final useUv = pin == null && fido.hasUv(dev);
        return fido.hmacSecret(dev, credentialIds, salt, pin: pin, uv: useUv);
      });
      if (result == null) throw const SecurityKeyException(SecurityKeyError.noHmacSecret);
      return result;
    } on SecurityKeyException catch (e) {
      // Another connected key may hold the credential.
      if (e.error != SecurityKeyError.notThisKey) rethrow;
      last = e;
    }
  }
  throw last ?? const SecurityKeyException(SecurityKeyError.notThisKey);
}

// ── libfido2 ────────────────────────────────────────────────────────────────

typedef _P = Pointer<Void>;

class _Fido {
  final DynamicLibrary _lib;

  static _Fido? open() {
    for (final name in const ['libfido2.so.1', 'libfido2.so']) {
      try {
        return _Fido._(DynamicLibrary.open(name));
      } catch (_) {}
    }
    return null;
  }

  _Fido._(this._lib) {
    _lib.lookupFunction<Void Function(Int32), void Function(int)>('fido_init')(0);
  }

  late final _strerr = _lib.lookupFunction<Pointer<Utf8> Function(Int32),
      Pointer<Utf8> Function(int)>('fido_strerr');

  late final _devInfoNew =
      _lib.lookupFunction<_P Function(Size), _P Function(int)>('fido_dev_info_new');
  late final _devInfoManifest = _lib.lookupFunction<Int32 Function(_P, Size, Pointer<Size>),
      int Function(_P, int, Pointer<Size>)>('fido_dev_info_manifest');
  late final _devInfoPtr = _lib
      .lookupFunction<_P Function(_P, Size), _P Function(_P, int)>('fido_dev_info_ptr');
  late final _devInfoPath = _lib.lookupFunction<Pointer<Utf8> Function(_P),
      Pointer<Utf8> Function(_P)>('fido_dev_info_path');
  late final _devInfoProduct = _lib.lookupFunction<Pointer<Utf8> Function(_P),
      Pointer<Utf8> Function(_P)>('fido_dev_info_product_string');
  late final _devInfoFree = _lib.lookupFunction<Void Function(Pointer<_P>, Size),
      void Function(Pointer<_P>, int)>('fido_dev_info_free');

  late final _devNew = _lib.lookupFunction<_P Function(), _P Function()>('fido_dev_new');
  late final _devOpen = _lib.lookupFunction<Int32 Function(_P, Pointer<Utf8>),
      int Function(_P, Pointer<Utf8>)>('fido_dev_open');
  late final _devClose =
      _lib.lookupFunction<Int32 Function(_P), int Function(_P)>('fido_dev_close');
  late final _devFree =
      _lib.lookupFunction<Void Function(Pointer<_P>), void Function(Pointer<_P>)>('fido_dev_free');
  late final _devIsFido2 =
      _lib.lookupFunction<Bool Function(_P), bool Function(_P)>('fido_dev_is_fido2');
  late final _devHasPin =
      _lib.lookupFunction<Bool Function(_P), bool Function(_P)>('fido_dev_has_pin');
  late final _devHasUv =
      _lib.lookupFunction<Bool Function(_P), bool Function(_P)>('fido_dev_has_uv');

  late final _credNew = _lib.lookupFunction<_P Function(), _P Function()>('fido_cred_new');
  late final _credFree = _lib
      .lookupFunction<Void Function(Pointer<_P>), void Function(Pointer<_P>)>('fido_cred_free');
  late final _credSetType =
      _lib.lookupFunction<Int32 Function(_P, Int32), int Function(_P, int)>('fido_cred_set_type');
  late final _credSetClientDataHash = _lib.lookupFunction<
      Int32 Function(_P, Pointer<Uint8>, Size),
      int Function(_P, Pointer<Uint8>, int)>('fido_cred_set_clientdata_hash');
  late final _credSetRp = _lib.lookupFunction<Int32 Function(_P, Pointer<Utf8>, Pointer<Utf8>),
      int Function(_P, Pointer<Utf8>, Pointer<Utf8>)>('fido_cred_set_rp');
  late final _credSetUser = _lib.lookupFunction<
      Int32 Function(_P, Pointer<Uint8>, Size, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>),
      int Function(_P, Pointer<Uint8>, int, Pointer<Utf8>, Pointer<Utf8>,
          Pointer<Utf8>)>('fido_cred_set_user');
  late final _credSetExtensions = _lib
      .lookupFunction<Int32 Function(_P, Int32), int Function(_P, int)>('fido_cred_set_extensions');
  late final _credSetRk =
      _lib.lookupFunction<Int32 Function(_P, Int32), int Function(_P, int)>('fido_cred_set_rk');
  late final _credSetUv =
      _lib.lookupFunction<Int32 Function(_P, Int32), int Function(_P, int)>('fido_cred_set_uv');
  late final _credIdPtr = _lib.lookupFunction<Pointer<Uint8> Function(_P),
      Pointer<Uint8> Function(_P)>('fido_cred_id_ptr');
  late final _credIdLen =
      _lib.lookupFunction<Size Function(_P), int Function(_P)>('fido_cred_id_len');
  late final _devMakeCred = _lib.lookupFunction<Int32 Function(_P, _P, Pointer<Utf8>),
      int Function(_P, _P, Pointer<Utf8>)>('fido_dev_make_cred');

  late final _assertNew = _lib.lookupFunction<_P Function(), _P Function()>('fido_assert_new');
  late final _assertFree = _lib.lookupFunction<Void Function(Pointer<_P>),
      void Function(Pointer<_P>)>('fido_assert_free');
  late final _assertSetRp = _lib.lookupFunction<Int32 Function(_P, Pointer<Utf8>),
      int Function(_P, Pointer<Utf8>)>('fido_assert_set_rp');
  late final _assertSetClientDataHash = _lib.lookupFunction<
      Int32 Function(_P, Pointer<Uint8>, Size),
      int Function(_P, Pointer<Uint8>, int)>('fido_assert_set_clientdata_hash');
  late final _assertAllowCred = _lib.lookupFunction<Int32 Function(_P, Pointer<Uint8>, Size),
      int Function(_P, Pointer<Uint8>, int)>('fido_assert_allow_cred');
  late final _assertSetExtensions = _lib.lookupFunction<Int32 Function(_P, Int32),
      int Function(_P, int)>('fido_assert_set_extensions');
  late final _assertSetHmacSalt = _lib.lookupFunction<Int32 Function(_P, Pointer<Uint8>, Size),
      int Function(_P, Pointer<Uint8>, int)>('fido_assert_set_hmac_salt');
  late final _assertSetUv =
      _lib.lookupFunction<Int32 Function(_P, Int32), int Function(_P, int)>('fido_assert_set_uv');
  late final _assertCount =
      _lib.lookupFunction<Size Function(_P), int Function(_P)>('fido_assert_count');
  late final _assertIdPtr = _lib.lookupFunction<Pointer<Uint8> Function(_P, Size),
      Pointer<Uint8> Function(_P, int)>('fido_assert_id_ptr');
  late final _assertIdLen =
      _lib.lookupFunction<Size Function(_P, Size), int Function(_P, int)>('fido_assert_id_len');
  late final _assertHmacPtr = _lib.lookupFunction<Pointer<Uint8> Function(_P, Size),
      Pointer<Uint8> Function(_P, int)>('fido_assert_hmac_secret_ptr');
  late final _assertHmacLen = _lib.lookupFunction<Size Function(_P, Size),
      int Function(_P, int)>('fido_assert_hmac_secret_len');
  late final _devGetAssert = _lib.lookupFunction<Int32 Function(_P, _P, Pointer<Utf8>),
      int Function(_P, _P, Pointer<Utf8>)>('fido_dev_get_assert');

  /// Connected FIDO devices as (path, product name), at most 16.
  List<(String, String)> devicePaths() {
    const max = 16;
    final list = _devInfoNew(max);
    if (list == nullptr) return const [];
    final found = calloc<Size>();
    final listPtr = calloc<_P>()..value = list;
    try {
      if (_devInfoManifest(list, max, found) != _ok) return const [];
      return [
        for (var i = 0; i < found.value; i++)
          (
            _string(_devInfoPath(_devInfoPtr(list, i))),
            _string(_devInfoProduct(_devInfoPtr(list, i))),
          )
      ].where((d) => d.$1.isNotEmpty).toList();
    } finally {
      _devInfoFree(listPtr, max);
      calloc.free(listPtr);
      calloc.free(found);
    }
  }

  T withDevice<T>(String path, T Function(_P dev) body) {
    final dev = _devNew();
    final devPtr = calloc<_P>()..value = dev;
    final cPath = path.toNativeUtf8();
    try {
      _check(_devOpen(dev, cPath));
      try {
        if (!_devIsFido2(dev)) {
          throw const SecurityKeyException(SecurityKeyError.failed, 'not a FIDO2 key');
        }
        return body(dev);
      } finally {
        _devClose(dev);
      }
    } finally {
      malloc.free(cPath);
      _devFree(devPtr);
      calloc.free(devPtr);
    }
  }

  bool hasPin(_P dev) => _devHasPin(dev);
  bool hasUv(_P dev) => _devHasUv(dev);

  Uint8List makeCredential(_P dev, {String? pin, required bool uv}) {
    final cred = _credNew();
    final credPtr = calloc<_P>()..value = cred;
    final arena = Arena();
    try {
      _check(_credSetType(cred, _coseEs256));
      final hash = _bytes(arena, _random(32));
      _check(_credSetClientDataHash(cred, hash, 32));
      _check(_credSetRp(cred, securityKeyRpId.toNativeUtf8(allocator: arena),
          'Passbubble'.toNativeUtf8(allocator: arena)));
      _check(_credSetUser(
        cred,
        _bytes(arena, _random(16)),
        16,
        'vault'.toNativeUtf8(allocator: arena),
        'Passbubble vault'.toNativeUtf8(allocator: arena),
        nullptr,
      ));
      _check(_credSetExtensions(cred, _extHmacSecret));
      _check(_credSetRk(cred, _optFalse));
      _check(_credSetUv(cred, uv ? _optTrue : _optOmit));
      _check(_devMakeCred(dev, cred, pin == null ? nullptr : pin.toNativeUtf8(allocator: arena)));
      final len = _credIdLen(cred);
      if (len == 0) throw const SecurityKeyException(SecurityKeyError.failed, 'no credential id');
      return Uint8List.fromList(_credIdPtr(cred).asTypedList(len));
    } finally {
      arena.releaseAll();
      _credFree(credPtr);
      calloc.free(credPtr);
    }
  }

  /// The hmac-secret output of whichever of [credentialIds] the key holds,
  /// or null when the key answered without one.
  SecurityKeyAssertion? hmacSecret(
    _P dev,
    List<Uint8List> credentialIds,
    Uint8List salt, {
    String? pin,
    required bool uv,
  }) {
    final assertion = _assertNew();
    final assertionPtr = calloc<_P>()..value = assertion;
    final arena = Arena();
    try {
      _check(_assertSetRp(assertion, securityKeyRpId.toNativeUtf8(allocator: arena)));
      _check(_assertSetClientDataHash(assertion, _bytes(arena, _random(32)), 32));
      for (final id in credentialIds) {
        _check(_assertAllowCred(assertion, _bytes(arena, id), id.length));
      }
      _check(_assertSetExtensions(assertion, _extHmacSecret));
      _check(_assertSetHmacSalt(assertion, _bytes(arena, salt), salt.length));
      if (uv) _check(_assertSetUv(assertion, _optTrue));
      _check(_devGetAssert(
          dev, assertion, pin == null ? nullptr : pin.toNativeUtf8(allocator: arena)));
      if (_assertCount(assertion) < 1) {
        throw const SecurityKeyException(SecurityKeyError.notThisKey);
      }
      final secretLen = _assertHmacLen(assertion, 0);
      if (secretLen == 0) return null;
      final secret = Uint8List.fromList(_assertHmacPtr(assertion, 0).asTypedList(secretLen));
      final idLen = _assertIdLen(assertion, 0);
      // With a one-entry allow list some keys leave the id out.
      final id = idLen > 0
          ? Uint8List.fromList(_assertIdPtr(assertion, 0).asTypedList(idLen))
          : credentialIds.length == 1
              ? credentialIds.single
              : throw const SecurityKeyException(SecurityKeyError.failed, 'no credential id');
      return SecurityKeyAssertion(id, secret);
    } finally {
      arena.releaseAll();
      _assertFree(assertionPtr);
      calloc.free(assertionPtr);
    }
  }

  void _check(int r) {
    if (r == _ok) return;
    throw SecurityKeyException(
      switch (r) {
        _errNoCredentials => SecurityKeyError.notThisKey,
        0x36 => SecurityKeyError.pinRequired, // PIN_REQUIRED
        0x31 || 0x33 => SecurityKeyError.pinInvalid, // PIN_INVALID, PIN_AUTH_INVALID
        0x32 || 0x34 || 0x3c => SecurityKeyError.blocked, // PIN_BLOCKED, PIN_AUTH_BLOCKED, UV_BLOCKED
        0x35 => SecurityKeyError.noUserVerification, // PIN_NOT_SET
        0x16 => SecurityKeyError.noHmacSecret, // UNSUPPORTED_EXTENSION
        // OPERATION_DENIED, KEEPALIVE_CANCEL, USER_ACTION_TIMEOUT, ACTION_TIMEOUT, UV_INVALID
        0x27 || 0x2d || 0x2f || 0x3a || 0x3f => SecurityKeyError.cancelled,
        -10 => SecurityKeyError.noDevice, // FIDO_ERR_NOTFOUND
        _ => SecurityKeyError.failed,
      },
      _string(_strerr(r)),
    );
  }

  static String _string(Pointer<Utf8> p) => p == nullptr ? '' : p.toDartString();

  static Pointer<Uint8> _bytes(Arena arena, Uint8List data) {
    final p = arena<Uint8>(data.isEmpty ? 1 : data.length);
    p.asTypedList(data.length).setAll(0, data);
    return p;
  }

  static Uint8List _random(int n) {
    final r = Random.secure();
    return Uint8List.fromList(List.generate(n, (_) => r.nextInt(256)));
  }
}
