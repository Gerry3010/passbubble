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

import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

import '../api/api_client.dart';
import '../api/models.dart';
import '../autofill/autofill_payload.dart';
import '../autofill/autofill_service.dart';
import '../crypto/vault_crypto.dart';
import '../crypto/ml_kem.dart';
import '../crypto/pin_crypto.dart';
import '../passkeys/passkey.dart';
import '../passkeys/passkey_vault.dart';
import '../securitykey/security_key.dart';

const _kUserIdKey = 'user_id';
const _kEmailKey = 'email';
const _kRoleKey = 'role';
const _kNameKey = 'name';
const _kKdfSaltKey = 'kdf_salt';
const _kKdfTimeKey = 'kdf_time';
const _kKdfMemoryKey = 'kdf_memory';
const _kEncPrivX25519Key = 'enc_priv_x25519';
const _kEncPrivMlkemKey = 'enc_priv_mlkem768';
const _kPubX25519Key = 'pub_x25519';
const _kPubMlkemKey = 'pub_mlkem768';

// PIN quick-unlock (device-local; the PIN itself is never stored).
const _kBioMasterKey = 'biometric_master';

const _kPinEnabledKey = 'pin_enabled';
const _kPinSaltKey = 'pin_salt';
const _kPinWrappedKey = 'pin_wrapped_master_key';
const _kPinMaxTriesKey = 'pin_max_tries';
const _kPinFailCountKey = 'pin_fail_count';
const _kPinIntervalDaysKey = 'pin_pw_interval_days';
const _kPinLastMasterUnlockKey = 'pin_last_master_unlock';

/// Every session-scoped key the app writes (besides the tokens, which
/// [ApiClient.clearTokens] owns). Logout / session expiry deletes exactly
/// these. Never `deleteAll()`: on web it clears the whole origin's
/// localStorage — the secure-storage AES key, settings such as
/// `auto_lock_minutes`, and the data every other open tab relies on.
const _kSessionKeys = [
  _kUserIdKey,
  _kEmailKey,
  _kRoleKey,
  _kNameKey,
  _kKdfSaltKey,
  _kKdfTimeKey,
  _kKdfMemoryKey,
  _kEncPrivX25519Key,
  _kEncPrivMlkemKey,
  _kPubX25519Key,
  _kPubMlkemKey,
  _kBioMasterKey,
  _kPinEnabledKey,
  _kPinSaltKey,
  _kPinWrappedKey,
  _kPinMaxTriesKey,
  _kPinFailCountKey,
  _kPinIntervalDaysKey,
  _kPinLastMasterUnlockKey,
  _kSecurityKeysKey,
  _kSecurityKeySaltKey,
];

// Security-key unlock (device-local): the enrolled keys with their wrapped
// master key, and the hmac-secret salt they share.
const _kSecurityKeysKey = 'security_keys';
const _kSecurityKeySaltKey = 'security_key_salt';

/// Outcome of a master-password unlock.
enum UnlockStatus {
  ok,

  /// The key material is there but the password does not decrypt it.
  wrongPassword,

  /// No key material on this device (never stored, or wiped meanwhile).
  missingKeys,

  /// Key material exists but cannot be read or decoded (corrupt storage).
  unreadableKeys,

  /// Anything else, e.g. the key derivation itself failed.
  failed,
}

final authServiceProvider = Provider<AuthService>(
  (ref) => AuthService(ref.watch(apiClientProvider),
      autofill: ref.watch(autofillBridgeProvider)),
);

final authStateProvider = StateNotifierProvider<AuthNotifier, AuthState>(
  (ref) => AuthNotifier(ref.watch(authServiceProvider)),
);

/// Bumped whenever a vault session starts or ends: login (incl. an account
/// switch), logout / session expiry, and every unlock — but not on lock.
/// Providers caching server data per session watch it, so a stale error
/// ("Session expired…") or the previous account's data never outlives a
/// re-login, and an unlock always shows fresh data.
final vaultSessionProvider =
    NotifierProvider<VaultSessionNotifier, int>(VaultSessionNotifier.new);

class VaultSessionNotifier extends Notifier<int> {
  @override
  int build() {
    ref.listen<AuthState>(authStateProvider, (prev, next) {
      final wasOpen = prev != null && prev.isLoggedIn && prev.isUnlocked;
      final isOpen = next.isLoggedIn && next.isUnlocked;
      if (prev?.userId != next.userId ||
          prev?.isLoggedIn != next.isLoggedIn ||
          (isOpen && !wasOpen)) {
        state++;
      }
    });
    return 0;
  }
}

class AuthState {
  final bool isLoggedIn;
  final bool isUnlocked;
  final String? userId;
  final String? email;
  final String? name;
  final String? role;

  const AuthState({
    this.isLoggedIn = false,
    this.isUnlocked = false,
    this.userId,
    this.email,
    this.name,
    this.role,
  });

  bool get isAdmin => role == 'admin';

  AuthState copyWith({
    bool? isLoggedIn,
    bool? isUnlocked,
    String? userId,
    String? email,
    String? name,
    String? role,
  }) =>
      AuthState(
        isLoggedIn: isLoggedIn ?? this.isLoggedIn,
        isUnlocked: isUnlocked ?? this.isUnlocked,
        userId: userId ?? this.userId,
        email: email ?? this.email,
        name: name ?? this.name,
        role: role ?? this.role,
      );
}

class AuthNotifier extends StateNotifier<AuthState> {
  final AuthService _svc;
  AuthNotifier(this._svc) : super(const AuthState());

  AuthService get svc => _svc;

  Future<void> init() async {
    // When the API layer detects a terminal 401 (refresh rejected), clear
    // everything locally and drop back to the login screen.
    _svc.api.setSessionExpiredCallback(() async {
      await _svc.clearLocalSession();
      state = const AuthState();
    });

    final (loggedIn, userId, email, name, role) = await _svc.loadSession();
    state = AuthState(
      isLoggedIn: loggedIn,
      userId: userId,
      email: email,
      name: name,
      role: role,
    );
  }

  /// Performs the password step. Returns a non-empty pending token when the
  /// account requires a 2FA code (caller should then prompt and call
  /// [verifyTotp]); returns null when login completed directly.
  Future<String?> login(String email, String password) async {
    final result = await _svc.login(email, password);
    if (result.session == null) return result.pendingToken;
    _applySession(result.session!);
    return null;
  }

  /// Completes a 2FA login with the user's code.
  Future<void> verifyTotp(
      String pendingToken, String code, String password) async {
    final session = await _svc.completeTotp(pendingToken, code, password);
    _applySession(session);
  }

  /// Requests a 2FA recovery email for an account stuck at the TOTP step.
  Future<void> requestTotpRecovery(String pendingToken) =>
      _svc.requestTotpRecovery(pendingToken);

  void _applySession(AuthSession session) {
    state = AuthState(
      isLoggedIn: true,
      // Without key material the server sent nothing to decrypt; the unlock
      // screen then explains instead of showing an unusable "open" vault.
      isUnlocked: _svc.hasVaultKeys,
      userId: session.userId,
      email: session.email,
      name: session.name,
      role: session.role,
    );
  }

  /// Returns null when logged in directly, or a pending-verification message
  /// that the UI should display before redirecting to the login screen.
  Future<String?> register(String email, String name, String password,
      String invitationToken) async {
    final pending =
        await _svc.register(email, name, password, invitationToken);
    if (pending != null) return pending;

    // SMTP disabled — session is live, load profile to populate state.
    final (_, userId, userEmail, userName, role) = await _svc.loadSession();
    state = AuthState(
      isLoggedIn: true,
      isUnlocked: _svc.hasVaultKeys,
      userId: userId,
      email: userEmail,
      name: userName,
      role: role,
    );
    return null;
  }

  Future<UnlockStatus> unlock(String masterPassword) async {
    final status = await _svc.unlockWithMasterPassword(masterPassword);
    if (status == UnlockStatus.ok) state = state.copyWith(isUnlocked: true);
    return status;
  }

  /// Unlocks via PIN. On success the vault is unlocked; otherwise the caller
  /// inspects the result (wrong PIN / expired / locked out) to update the UI.
  Future<PinUnlockResult> unlockWithPin(String pin) async {
    final result = await _svc.unlockWithPin(pin);
    if (result.status == PinUnlockStatus.ok) {
      state = state.copyWith(isUnlocked: true);
    }
    return result;
  }

  Future<PinStatus> pinStatus() => _svc.pinStatus();

  /// Enables PIN quick-unlock (requires the master password). Returns false when
  /// the master password is wrong.
  Future<bool> enablePin(String masterPassword, String pin, int intervalDays) =>
      _svc.enablePin(masterPassword, pin, intervalDays: intervalDays);

  Future<void> disablePin() => _svc.disablePin();

  /// Unlocks with an enrolled FIDO2 key; see [AuthService.unlockWithSecurityKey].
  Future<void> unlockWithSecurityKey({String? pin}) async {
    await _svc.unlockWithSecurityKey(pin: pin);
    state = state.copyWith(isUnlocked: true);
  }

  /// Locks the vault: clears the in-memory private keys but keeps the session.
  /// The router redirects to the unlock screen; the master password re-derives
  /// the keys from the still-stored encrypted material.
  void lock() {
    if (!state.isLoggedIn || !state.isUnlocked) return;
    _svc.lock();
    state = state.copyWith(isUnlocked: false);
  }

  Future<void> logout() async {
    await _svc.logout();
    state = const AuthState();
  }
}

typedef AuthSession = ({String userId, String email, String name, String role});

/// AuthService manages login/logout/unlock and persists key material securely.
class AuthService {
  final ApiClient _api;
  final _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  // In-memory private keys (cleared on logout)
  Uint8List? _privX25519;
  Uint8List? _privMLKEM;

  // Exposed for vault operations
  Uint8List? get privX25519 => _privX25519;
  Uint8List? get privMLKEM => _privMLKEM;

  /// Whether the private keys are in memory, i.e. the vault is usable.
  bool get hasVaultKeys => _privX25519 != null;

  // System-autofill bridge: Android, iOS and macOS (no-op elsewhere).
  final AutofillBridge _autofill;

  // FIDO2 keys for unlocking (libfido2 on Linux; unavailable elsewhere).
  final SecurityKeyBackend _securityKeys;

  AuthService(
    this._api, {
    AutofillBridge autofill = const AutofillBridge(),
    SecurityKeyBackend? securityKeys,
  })  : _autofill = autofill,
        _securityKeys = securityKeys ?? createSecurityKeyBackend();

  ApiClient get api => _api;

  /// Re-syncs the system autofill caches (call after entries change:
  /// create / update / delete / import). Best-effort; never throws.
  Future<void> refreshAutofill() => _syncAutofill();

  /// The sync running now; the next one waits for it, so two of them never
  /// save the same pending passkey twice.
  Future<void> _syncing = Future.value();

  /// Decrypts every entry and hands the ready-to-fill credentials to the system
  /// autofill consumers — the Android autofill service and the iOS/macOS
  /// credential-provider extensions — which can't do the hybrid-KEM crypto
  /// themselves. The app owns the crypto; the platforms just read the cached
  /// result. On iOS and macOS it first saves the passkeys the extension created
  /// meanwhile, then hands over every passkey of the vault too. No-op while
  /// locked or when no platform consumes it. Best-effort; never throws.
  Future<void> _syncAutofill() {
    final run = _syncing.then((_) => _syncAutofillNow()).onError((_, _) {});
    _syncing = run;
    return run;
  }

  Future<void> _syncAutofillNow() async {
    final privX = privX25519;
    final privM = privMLKEM;
    if (privX == null) return; // vault locked

    final apple = _autofill.isApple;
    final androidOk = await _autofill.isSupported();
    if (!androidOk && !apple) return; // no autofill consumer here
    if (apple) await _savePendingPasskeys();
    try {
      // One round-trip: every entry with its encrypted_data + the caller's key.
      final entries = await _api.listEntriesFull();
      final creds = <Map<String, Object>>[];
      final appleCreds = <Map<String, Object>>[];
      final passkeys = <Map<String, dynamic>>[];
      for (final e in entries) {
        if (e.entryKey == null || e.encryptedData.isEmpty) continue;
        try {
          final dataKey = await VaultCrypto.decryptDataKey(
            e.entryKey!.encryptedKey,
            privX,
            privM ?? Uint8List(0),
          );
          final data = await VaultCrypto.decryptEntryData(
            e.encryptedData,
            Uint8List.fromList(dataKey),
          );
          for (final record in passkeyRecordsOf(data)) {
            passkeys.add({...record, 'entry_id': e.id, 'entry_name': e.name});
          }
          final cred = autofillCredential(e, data);
          if (cred == null) continue;
          creds.add(cred);
          if (apple) appleCreds.add({...cred, ...appleCredentialDetails(e, data)});
        } catch (_) {
          // Skip entries that fail to decrypt rather than aborting the sync.
        }
      }
      // Android (no-op elsewhere)
      await _autofill.updateCredentials(jsonEncode(creds));
      if (apple) {
        await _autofill.syncIosCredentials(jsonEncode(appleCreds));
        await _autofill.syncPasskeys(jsonEncode(passkeys));
      }
    } catch (_) {
      // Network/other failure: leave the previous cache in place.
    }
  }

  /// Saves the passkeys the AutoFill extension created into the vault (see
  /// [attachPasskey]), then tells it which ones it may drop: exactly those
  /// saved, by the credential id it wrote, so one created meanwhile stays.
  Future<void> _savePendingPasskeys() async {
    final List<Object?> pending;
    try {
      final decoded = jsonDecode(await _autofill.readPendingPasskeys());
      if (decoded is! List || decoded.isEmpty) return;
      pending = decoded;
    } catch (_) {
      return;
    }
    final saved = <String>[];
    for (final item in pending) {
      if (item is! Map) continue;
      final record = item.cast<String, dynamic>();
      final id = record['credential_id'];
      if (id is! String || id.isEmpty) continue;
      try {
        await attachPasskey(_api, this, record);
        saved.add(id);
      } catch (_) {
        // Stays pending; the next unlock tries again.
      }
    }
    await _autofill.clearPendingPasskeys(saved);
  }

  Future<void> clearLocalSession() async {
    _privX25519 = null;
    _privMLKEM = null;
    await _api.clearTokens();
    await _wipeSessionStorage();
    await _autofill.clearVault();
  }

  /// Deletes the session's secrets (user, key material, PIN, biometric; the
  /// tokens go via [ApiClient.clearTokens]) key by key. App configuration —
  /// the server URL, auto-lock interval, one-time hints — stays, and so does
  /// anything else on the origin (see [_kSessionKeys]).
  Future<void> _wipeSessionStorage() async {
    for (final key in _kSessionKeys) {
      try {
        await _storage.delete(key: key);
      } catch (_) {
        // Keep deleting the rest; one failing key must not leave the others.
      }
    }
  }

  Future<(bool, String?, String?, String?, String?)> loadSession() async {
    final userId = await _storage.read(key: _kUserIdKey);
    final email = await _storage.read(key: _kEmailKey);
    final name = await _storage.read(key: _kNameKey);
    final role = await _storage.read(key: _kRoleKey);
    return (userId != null, userId, email, name, role);
  }

  /// Performs the password step. When the account has 2FA enabled the returned
  /// record has a null [session] and a non-empty [pendingToken]; the caller must
  /// then call [completeTotp] with the user's code. Otherwise the session is
  /// fully established (tokens persisted, vault unlocked).
  Future<({AuthSession? session, String pendingToken})> login(
      String email, String password) async {
    final resp = await _api.login(email, password);
    if (resp.requiresTotp) {
      return (session: null, pendingToken: resp.pendingToken);
    }
    return (session: await _establishSession(password, resp), pendingToken: '');
  }

  /// Completes a 2FA login: verifies the code, then establishes the session.
  /// [password] is needed to re-derive the master key for the local unlock.
  Future<AuthSession> completeTotp(
      String pendingToken, String code, String password) async {
    final resp = await _api.verifyTotp(pendingToken, code);
    return _establishSession(password, resp);
  }

  /// Requests a 2FA recovery email for an account stuck at the TOTP step.
  Future<void> requestTotpRecovery(String pendingToken) =>
      _api.requestTotpRecovery(pendingToken);

  Future<AuthSession> _establishSession(
      String password, LoginResponse resp) async {
    await _api.setTokens(resp.accessToken, resp.refreshToken);
    await _persistKeyMaterial(resp);

    // Unlock private keys immediately
    await _deriveAndUnlock(password, resp);

    return (
      userId: resp.userId,
      email: resp.email,
      name: resp.name,
      role: resp.role,
    );
  }

  /// Registers a new account. Returns null when the user is immediately
  /// logged in (SMTP disabled), or a pending-verification message when the
  /// server requires email confirmation before the account is active.
  Future<String?> register(
    String email,
    String name,
    String password,
    String invitationToken,
  ) async {
    // Generate key material client-side
    final keyPair = await VaultCrypto.generateX25519KeyPair();
    final pubBytes =
        Uint8List.fromList((await keyPair.extractPublicKey()).bytes);
    final privBytes = Uint8List.fromList(
      (await keyPair.extract()).bytes,
    );
    final salt = VaultCrypto.randomSalt();
    final masterKey = await VaultCrypto.deriveMasterKey(password, salt);
    final encPrivX25519 = await VaultCrypto.encrypt(masterKey, privBytes);

    // Real ML-KEM-768 keypair → post-quantum hybrid encryption from the start.
    final (privMlkemBytes, pubMlkem) = await mlKemGenerate();
    final encPrivMlkem = await VaultCrypto.encrypt(masterKey, privMlkemBytes);

    final req = RegisterRequest(
      email: email,
      name: name,
      password: password,
      invitationToken: invitationToken,
      pubX25519: base64.encode(pubBytes),
      pubMlkem768: base64.encode(pubMlkem),
      encPrivX25519: base64.encode(encPrivX25519),
      encPrivMlkem768: base64.encode(encPrivMlkem),
      kdfSalt: base64.encode(salt),
    );
    final result = await _api.register(req);

    // Server requires email verification — no tokens yet.
    if (result.session == null) return result.pendingMessage;

    final resp = result.session!;
    await _api.setTokens(resp.accessToken, resp.refreshToken);

    // Store the key material that came back (server echoes pub keys)
    await _storage.write(key: _kUserIdKey, value: resp.userId);
    await _storage.write(key: _kEmailKey, value: resp.email);
    await _storage.write(key: _kNameKey, value: resp.name);
    await _storage.write(key: _kRoleKey, value: resp.role);
    await _storage.write(key: _kKdfSaltKey, value: base64.encode(salt));
    await _storage.write(key: _kKdfTimeKey, value: '3');
    await _storage.write(key: _kKdfMemoryKey, value: '65536');
    await _storage.write(
        key: _kEncPrivX25519Key, value: base64.encode(encPrivX25519));
    await _storage.write(
        key: _kEncPrivMlkemKey, value: base64.encode(encPrivMlkem));
    await _storage.write(key: _kPubX25519Key, value: base64.encode(pubBytes));
    await _storage.write(key: _kPubMlkemKey, value: base64.encode(pubMlkem));

    _privX25519 = privBytes;
    _privMLKEM = privMlkemBytes;

    unawaited(_syncAutofill());
    return null;
  }

  /// Bool wrapper around [unlockWithMasterPassword] for callers that only
  /// need to verify the master password.
  Future<bool> unlock(String masterPassword) async =>
      await unlockWithMasterPassword(masterPassword) == UnlockStatus.ok;

  /// Decrypts the stored private keys with [masterPassword]. Tells a wrong
  /// password apart from missing or unreadable local key material, which no
  /// password can fix (the user has to sign in again).
  Future<UnlockStatus> unlockWithMasterPassword(String masterPassword) async {
    final String? saltB64, timeStr, memStr, encPrivX25519B64, encPrivMlkemB64;
    try {
      saltB64 = await _storage.read(key: _kKdfSaltKey);
      timeStr = await _storage.read(key: _kKdfTimeKey);
      memStr = await _storage.read(key: _kKdfMemoryKey);
      encPrivX25519B64 = await _storage.read(key: _kEncPrivX25519Key);
      encPrivMlkemB64 = await _storage.read(key: _kEncPrivMlkemKey);
    } catch (_) {
      // e.g. web: the values were encrypted under a storage key that is gone.
      return UnlockStatus.unreadableKeys;
    }
    if (saltB64 == null ||
        saltB64.isEmpty ||
        encPrivX25519B64 == null ||
        encPrivX25519B64.isEmpty) {
      return UnlockStatus.missingKeys;
    }

    final Uint8List salt, encPrivX;
    Uint8List? encPrivM;
    try {
      salt = base64.decode(saltB64);
      encPrivX = base64.decode(encPrivX25519B64);
      // X25519-only accounts store an empty ML-KEM key; treat it as absent.
      if (encPrivMlkemB64 != null && encPrivMlkemB64.isNotEmpty) {
        encPrivM = base64.decode(encPrivMlkemB64);
      }
    } on FormatException {
      return UnlockStatus.unreadableKeys;
    }

    final SecretKey masterKey;
    try {
      masterKey = await VaultCrypto.deriveMasterKey(
        masterPassword,
        salt,
        memory: int.tryParse(memStr ?? '65536') ?? 65536,
        iterations: int.tryParse(timeStr ?? '3') ?? 3,
      );
    } catch (_) {
      return UnlockStatus.failed;
    }

    final Uint8List privX;
    try {
      privX = await VaultCrypto.decrypt(masterKey, encPrivX);
    } on SecretBoxAuthenticationError {
      return UnlockStatus.wrongPassword;
    } catch (_) {
      return UnlockStatus.unreadableKeys;
    }
    Uint8List? privM;
    if (encPrivM != null) {
      try {
        privM = await VaultCrypto.decrypt(masterKey, encPrivM);
      } catch (_) {
        // The password is right (X25519 decrypted), so this blob is damaged.
        return UnlockStatus.unreadableKeys;
      }
    }
    _privX25519 = privX;
    _privMLKEM = privM;

    // A successful master-password unlock restarts the PIN re-auth interval.
    // Bookkeeping only: a storage hiccup here must not fail the unlock.
    try {
      await _onMasterUnlock();
    } catch (_) {}
    unawaited(_syncAutofill());
    return UnlockStatus.ok;
  }

  /// Clears the in-memory private keys without touching the persisted session
  /// or tokens, so the vault can be re-unlocked with the master password.
  void lock() {
    _privX25519 = null;
    _privMLKEM = null;
    unawaited(_autofill.lockVault());
  }

  Future<void> logout() async {
    // Best-effort server-side revocation; the local wipe happens regardless.
    try {
      await _api.logout();
    } catch (_) {}
    await _api.clearTokens();
    await _wipeSessionStorage();
    _privX25519 = null;
    _privMLKEM = null;
    await _autofill.clearVault();
  }

  Future<String?> getPubX25519() => _storage.read(key: _kPubX25519Key);
  Future<String?> getPubMlkem768() => _storage.read(key: _kPubMlkemKey);
  Future<String?> getUserId() => _storage.read(key: _kUserIdKey);

  // ── Biometric quick-unlock ─────────────────────────────────────────────────

  /// Caches the master password so biometric auth can retrieve and use it.
  Future<void> saveBiometricMasterPassword(String password) =>
      _storage.write(key: _kBioMasterKey, value: password);

  /// Returns the cached master password if biometric unlock was previously set up.
  Future<String?> loadBiometricMasterPassword() =>
      _storage.read(key: _kBioMasterKey);

  Future<bool> hasBiometricMasterPassword() async =>
      (await _storage.read(key: _kBioMasterKey)) != null;

  Future<void> disableBiometric() => _storage.delete(key: _kBioMasterKey);

  // ── Post-quantum key upgrade ────────────────────────────────────────────────

  /// ML-KEM-768 encapsulation (public) key size. X25519-only accounts (created by
  /// older app versions) store a 32-byte placeholder, so a mismatch means the
  /// account has no real post-quantum key yet.
  static const int _mlkem768PubLen = 1184;

  /// True when [pubMlkem768Base64] is a placeholder rather than a real ML-KEM key.
  static bool isPlaceholderMlkemKey(String? pubMlkem768Base64) {
    if (pubMlkem768Base64 == null || pubMlkem768Base64.isEmpty) return true;
    try {
      return base64.decode(pubMlkem768Base64).length != _mlkem768PubLen;
    } catch (_) {
      return true;
    }
  }

  /// Whether this account still needs the post-quantum (hybrid) upgrade.
  Future<bool> needsKeyUpgrade() async =>
      isPlaceholderMlkemKey(await _storage.read(key: _kPubMlkemKey));

  /// Retrofits a real ML-KEM-768 keypair onto an X25519-only account and re-wraps
  /// every owned entry's data key to hybrid. The X25519 keypair is kept (so
  /// entries shared to us stay readable); entries that fail to re-wrap remain
  /// classical and readable, so this is safe to re-run. Returns the counts.
  Future<({int rewrapped, int failed})> upgradeToHybrid(String masterPassword) async {
    final saltB64 = await _storage.read(key: _kKdfSaltKey);
    final timeStr = await _storage.read(key: _kKdfTimeKey);
    final memStr = await _storage.read(key: _kKdfMemoryKey);
    final encPrivX25519B64 = await _storage.read(key: _kEncPrivX25519Key);
    final pubXB64 = await _storage.read(key: _kPubX25519Key);
    final userId = await _storage.read(key: _kUserIdKey);
    if (saltB64 == null || encPrivX25519B64 == null || pubXB64 == null || userId == null) {
      throw Exception('Missing key material — please log in again');
    }

    final masterKey = await VaultCrypto.deriveMasterKey(
      masterPassword,
      base64.decode(saltB64),
      memory: int.tryParse(memStr ?? '65536') ?? 65536,
      iterations: int.tryParse(timeStr ?? '3') ?? 3,
    );

    // Verify the master password by decrypting the existing X25519 private key.
    final Uint8List oldPrivX;
    try {
      oldPrivX = await VaultCrypto.decrypt(masterKey, base64.decode(encPrivX25519B64));
    } catch (_) {
      throw Exception('Wrong master password');
    }

    // Generate the real ML-KEM keypair and persist it (X25519 unchanged).
    final (newPrivM, newPubM) = await mlKemGenerate();
    final encNewPrivM = await VaultCrypto.encrypt(masterKey, newPrivM);
    final newPubMB64 = base64.encode(newPubM);
    final encNewPrivMB64 = base64.encode(encNewPrivM);

    await _api.updateKeys(UpdateKeysRequest(
      pubX25519: pubXB64,
      pubMlkem768: newPubMB64,
      encPrivX25519: encPrivX25519B64,
      encPrivMlkem768: encNewPrivMB64,
    ));
    await _storage.write(key: _kPubMlkemKey, value: newPubMB64);
    await _storage.write(key: _kEncPrivMlkemKey, value: encNewPrivMB64);
    _privX25519 = oldPrivX;
    _privMLKEM = newPrivM;

    // Re-wrap each owned entry: decrypt with old keys (legacy needs only X25519),
    // re-encrypt to (X25519, new ML-KEM).
    var rewrapped = 0;
    var failed = 0;
    final entries = await _api.listEntries();
    for (final e in entries) {
      try {
        final full = await _api.getEntry(e.id);
        final ek = full.entryKey;
        if (ek == null) {
          failed++;
          continue;
        }
        final dataKey = await VaultCrypto.decryptDataKey(ek.encryptedKey, oldPrivX, newPrivM);
        final newEnc = await VaultCrypto.encryptDataKey(
            Uint8List.fromList(dataKey), pubXB64, newPubMB64);
        await _api.updateEntry(
          e.id,
          UpdateEntryRequest(
            folderId: full.folderId,
            entryKeys: [EntryKey(userId: userId, encryptedKey: newEnc)],
          ),
        );
        rewrapped++;
      } catch (_) {
        failed++;
      }
    }
    return (rewrapped: rewrapped, failed: failed);
  }

  Future<void> _persistKeyMaterial(LoginResponse resp) async {
    await _storage.write(key: _kUserIdKey, value: resp.userId);
    await _storage.write(key: _kEmailKey, value: resp.email);
    await _storage.write(key: _kNameKey, value: resp.name);
    await _storage.write(key: _kRoleKey, value: resp.role);
    await _storage.write(key: _kKdfSaltKey, value: resp.kdfSalt);
    await _storage.write(key: _kKdfTimeKey, value: resp.kdfTime.toString());
    await _storage.write(key: _kKdfMemoryKey, value: resp.kdfMemory.toString());
    await _storage.write(key: _kEncPrivX25519Key, value: resp.encPrivX25519);
    await _storage.write(key: _kEncPrivMlkemKey, value: resp.encPrivMlkem768);
    await _storage.write(key: _kPubX25519Key, value: resp.pubX25519);
    await _storage.write(key: _kPubMlkemKey, value: resp.pubMlkem768);
  }

  // ── PIN quick-unlock ───────────────────────────────────────────────────────

  Future<bool> isPinEnabled() async =>
      (await _storage.read(key: _kPinEnabledKey)) == '1';

  /// Returns the current PIN configuration for the settings/unlock UI.
  Future<PinStatus> pinStatus() async {
    if (!await isPinEnabled()) return const PinStatus(enabled: false);
    final intervalDays = int.tryParse(
            await _storage.read(key: _kPinIntervalDaysKey) ?? '') ??
        PinCrypto.defaultIntervalDays;
    final maxTries =
        int.tryParse(await _storage.read(key: _kPinMaxTriesKey) ?? '') ??
            PinCrypto.defaultMaxTries;
    final failCount =
        int.tryParse(await _storage.read(key: _kPinFailCountKey) ?? '') ?? 0;
    return PinStatus(
      enabled: true,
      expired: await _pinExpired(intervalDays),
      intervalDays: intervalDays,
      triesRemaining: (maxTries - failCount).clamp(0, maxTries),
    );
  }

  Future<bool> _pinExpired(int intervalDays) async {
    final lastStr = await _storage.read(key: _kPinLastMasterUnlockKey);
    final last = int.tryParse(lastStr ?? '');
    if (last == null) return true;
    final deadline = last + PinCrypto.clampIntervalDays(intervalDays) * 86400000;
    return DateTime.now().millisecondsSinceEpoch >= deadline;
  }

  /// Resets the PIN re-auth interval + failure counter after a master-password
  /// unlock. No-op when no PIN is configured.
  Future<void> _onMasterUnlock() async {
    if (!await isPinEnabled()) return;
    await _storage.write(
      key: _kPinLastMasterUnlockKey,
      value: DateTime.now().millisecondsSinceEpoch.toString(),
    );
    await _storage.write(key: _kPinFailCountKey, value: '0');
  }

  /// Enables PIN quick-unlock. Requires the master password (re-derives the
  /// master key and authorizes the change). [intervalDays] is clamped to 1..60.
  /// Returns false if the master password is wrong.
  Future<bool> enablePin(
    String masterPassword,
    String pin, {
    int intervalDays = PinCrypto.defaultIntervalDays,
  }) async {
    final masterKeyBytes = await _verifiedMasterKey(masterPassword);
    if (masterKeyBytes == null) return false;
    final pinSalt = VaultCrypto.randomSalt(PinCrypto.saltLen);
    final wrapped = await PinCrypto.wrapMasterKey(masterKeyBytes, pin, pinSalt);

    await _storage.write(key: _kPinEnabledKey, value: '1');
    await _storage.write(key: _kPinSaltKey, value: base64.encode(pinSalt));
    await _storage.write(key: _kPinWrappedKey, value: base64.encode(wrapped));
    await _storage.write(
        key: _kPinMaxTriesKey, value: PinCrypto.defaultMaxTries.toString());
    await _storage.write(key: _kPinFailCountKey, value: '0');
    await _storage.write(
      key: _kPinIntervalDaysKey,
      value: PinCrypto.clampIntervalDays(intervalDays).toString(),
    );
    await _storage.write(
      key: _kPinLastMasterUnlockKey,
      value: DateTime.now().millisecondsSinceEpoch.toString(),
    );
    return true;
  }

  /// Removes all PIN quick-unlock state.
  Future<void> disablePin() async {
    await _storage.delete(key: _kPinEnabledKey);
    await _storage.delete(key: _kPinSaltKey);
    await _storage.delete(key: _kPinWrappedKey);
    await _storage.delete(key: _kPinMaxTriesKey);
    await _storage.delete(key: _kPinFailCountKey);
    await _storage.delete(key: _kPinIntervalDaysKey);
    await _storage.delete(key: _kPinLastMasterUnlockKey);
  }

  /// Unlocks the vault using the PIN. On the Nth wrong attempt the PIN is wiped
  /// (PinUnlockStatus.lockedOut). If the re-auth interval elapsed it returns
  /// PinUnlockStatus.expired without consuming an attempt.
  Future<PinUnlockResult> unlockWithPin(String pin) async {
    if (!await isPinEnabled()) {
      return const PinUnlockResult(PinUnlockStatus.notEnabled);
    }
    final intervalDays = int.tryParse(
            await _storage.read(key: _kPinIntervalDaysKey) ?? '') ??
        PinCrypto.defaultIntervalDays;
    if (await _pinExpired(intervalDays)) {
      return const PinUnlockResult(PinUnlockStatus.expired);
    }

    final maxTries =
        int.tryParse(await _storage.read(key: _kPinMaxTriesKey) ?? '') ??
            PinCrypto.defaultMaxTries;
    final failCount =
        int.tryParse(await _storage.read(key: _kPinFailCountKey) ?? '') ?? 0;

    // Persist the incremented counter BEFORE the attempt so killing the app
    // mid-attempt cannot reset it and bypass the lockout.
    final newCount = failCount + 1;
    await _storage.write(key: _kPinFailCountKey, value: newCount.toString());

    final saltB64 = await _storage.read(key: _kPinSaltKey);
    final wrappedB64 = await _storage.read(key: _kPinWrappedKey);
    final encPrivX25519B64 = await _storage.read(key: _kEncPrivX25519Key);
    final encPrivMlkemB64 = await _storage.read(key: _kEncPrivMlkemKey);
    if (saltB64 == null || wrappedB64 == null || encPrivX25519B64 == null) {
      return const PinUnlockResult(PinUnlockStatus.notEnabled);
    }

    try {
      final masterKeyBytes = await PinCrypto.unwrapMasterKey(
        base64.decode(wrappedB64),
        pin,
        base64.decode(saltB64),
      );
      final masterKey = SecretKey(masterKeyBytes);
      // Decrypt into locals so a half-failed attempt leaves no key in memory.
      final privX = await VaultCrypto.decrypt(
        masterKey,
        base64.decode(encPrivX25519B64),
      );
      final privM = encPrivMlkemB64 != null && encPrivMlkemB64.isNotEmpty
          ? await VaultCrypto.decrypt(masterKey, base64.decode(encPrivMlkemB64))
          : null;
      _privX25519 = privX;
      _privMLKEM = privM;
    } catch (_) {
      if (newCount >= maxTries) {
        await disablePin();
        return const PinUnlockResult(PinUnlockStatus.lockedOut);
      }
      return PinUnlockResult(
        PinUnlockStatus.wrongPin,
        triesRemaining: maxTries - newCount,
      );
    }

    // Success: reset the failure counter (the interval is NOT reset — only a
    // master-password unlock restarts it).
    await _storage.write(key: _kPinFailCountKey, value: '0');
    unawaited(_syncAutofill());
    return const PinUnlockResult(PinUnlockStatus.ok);
  }

  /// The master key for [masterPassword], or null when the password does not
  /// decrypt this device's key material.
  Future<Uint8List?> _verifiedMasterKey(String masterPassword) async {
    final saltB64 = await _storage.read(key: _kKdfSaltKey);
    final encPrivX25519B64 = await _storage.read(key: _kEncPrivX25519Key);
    if (saltB64 == null || encPrivX25519B64 == null) return null;

    final salt = base64.decode(saltB64);
    final time = int.tryParse(await _storage.read(key: _kKdfTimeKey) ?? '3') ?? 3;
    final memory =
        int.tryParse(await _storage.read(key: _kKdfMemoryKey) ?? '65536') ?? 65536;

    final masterKey = await VaultCrypto.deriveMasterKey(
      masterPassword,
      salt,
      memory: memory,
      iterations: time,
    );
    // Verify the master password before trusting the derived key.
    try {
      await VaultCrypto.decrypt(masterKey, base64.decode(encPrivX25519B64));
    } catch (_) {
      return null;
    }
    return Uint8List.fromList(await masterKey.extractBytes());
  }

  // ── Security-key unlock ────────────────────────────────────────────────────

  /// Whether this platform can talk to FIDO2 keys (libfido2 on Linux).
  bool get securityKeysSupported => _securityKeys.isAvailable;

  /// The keys enrolled on this device, oldest first.
  Future<List<EnrolledSecurityKey>> securityKeys() async =>
      EnrolledSecurityKey.listFromJson(await _storage.read(key: _kSecurityKeysKey));

  /// Enrolls the connected key: checks [masterPassword], makes a credential
  /// with hmac-secret on the key and stores the master key wrapped with its
  /// secret. The user confirms on the key twice. Returns null when the master
  /// password is wrong; key problems throw [SecurityKeyException] (ask for
  /// [pin] and retry on [SecurityKeyError.pinRequired]).
  Future<EnrolledSecurityKey?> addSecurityKey(
    String masterPassword, {
    String name = '',
    String? pin,
  }) async {
    final masterKey = await _verifiedMasterKey(masterPassword);
    if (masterKey == null) return null;
    final saltB64 = await _storage.read(key: _kSecurityKeySaltKey);
    final salt = saltB64 != null ? base64.decode(saltB64) : VaultCrypto.randomSalt(32);

    final enrollment = await _securityKeys.enroll(salt: salt, pin: pin);
    final key = EnrolledSecurityKey(
      id: const Uuid().v4(),
      name: name.trim().isNotEmpty
          ? name.trim()
          : (enrollment.deviceName.isNotEmpty ? enrollment.deviceName : 'Security key'),
      credentialId: enrollment.credentialId,
      wrapped: await SecurityKeyCrypto.wrap(
          masterKey, enrollment.secret, enrollment.credentialId),
      createdAt: DateTime.now().toUtc(),
    );
    if (saltB64 == null) {
      await _storage.write(key: _kSecurityKeySaltKey, value: base64.encode(salt));
    }
    await _storage.write(
      key: _kSecurityKeysKey,
      value: EnrolledSecurityKey.listToJson([...await securityKeys(), key]),
    );
    return key;
  }

  /// Forgets one enrolled key. The credential stays on the key itself.
  Future<void> removeSecurityKey(String id) async {
    final rest = [for (final k in await securityKeys()) if (k.id != id) k];
    if (rest.isEmpty) {
      await _storage.delete(key: _kSecurityKeysKey);
      await _storage.delete(key: _kSecurityKeySaltKey);
    } else {
      await _storage.write(key: _kSecurityKeysKey, value: EnrolledSecurityKey.listToJson(rest));
    }
  }

  /// Unlocks the vault with a connected, enrolled key. The user confirms on
  /// the key once. Throws [SecurityKeyException]; on
  /// [SecurityKeyError.pinRequired] ask for the key's [pin] and call again.
  Future<void> unlockWithSecurityKey({String? pin}) async {
    final keys = await securityKeys();
    final saltB64 = await _storage.read(key: _kSecurityKeySaltKey);
    if (keys.isEmpty || saltB64 == null) {
      throw const SecurityKeyException(SecurityKeyError.notEnrolled);
    }
    final assertion = await _securityKeys.secret(
      credentialIds: [for (final k in keys) k.credentialId],
      salt: base64.decode(saltB64),
      pin: pin,
    );
    final key = keys.where((k) => listEquals(k.credentialId, assertion.credentialId)).firstOrNull;
    if (key == null) throw const SecurityKeyException(SecurityKeyError.notThisKey);

    final encPrivX25519B64 = await _storage.read(key: _kEncPrivX25519Key);
    final encPrivMlkemB64 = await _storage.read(key: _kEncPrivMlkemKey);
    if (encPrivX25519B64 == null) {
      throw const SecurityKeyException(SecurityKeyError.failed, 'no vault keys on this device');
    }
    try {
      final masterKey = SecretKey(
          await SecurityKeyCrypto.unwrap(key.wrapped, assertion.secret, key.credentialId));
      // Decrypt into locals so a half-failed attempt leaves no key in memory.
      final privX = await VaultCrypto.decrypt(masterKey, base64.decode(encPrivX25519B64));
      final privM = encPrivMlkemB64 != null && encPrivMlkemB64.isNotEmpty
          ? await VaultCrypto.decrypt(masterKey, base64.decode(encPrivMlkemB64))
          : null;
      _privX25519 = privX;
      _privMLKEM = privM;
    } catch (_) {
      // The key answered, but its secret opens nothing: enrolled for another
      // vault or the master password changed since.
      throw const SecurityKeyException(SecurityKeyError.failed,
          'this key does not open the vault any more. Remove it and add it again.');
    }
    unawaited(_syncAutofill());
  }

  Future<void> _deriveAndUnlock(String password, LoginResponse resp) async {
    // Never carry keys over from an earlier session into this one.
    _privX25519 = null;
    _privMLKEM = null;
    if (resp.kdfSalt.isEmpty || resp.encPrivX25519.isEmpty) return;
    final salt = base64.decode(resp.kdfSalt);
    final masterKey = await VaultCrypto.deriveMasterKey(
      password,
      salt,
      memory: resp.kdfMemory,
      iterations: resp.kdfTime,
    );
    _privX25519 = await VaultCrypto.decrypt(
      masterKey,
      base64.decode(resp.encPrivX25519),
    );
    if (resp.encPrivMlkem768.isNotEmpty) {
      _privMLKEM = await VaultCrypto.decrypt(masterKey, base64.decode(resp.encPrivMlkem768));
    }
    unawaited(_syncAutofill());
  }
}
