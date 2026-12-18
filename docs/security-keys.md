# Unlocking with a security key

The Linux desktop app can unlock the vault with a FIDO2 security key instead of
the master password: a YubiKey, or an iPhone running PhoneKey, which shows up
on Linux as a USB key. The server is not involved. Each device enrols its own
keys, and signing out forgets them.

## Requirements

- libfido2 from the distribution (Arch `libfido2`, Debian `libfido2-1`). The
  app opens `libfido2.so.1`; without it the settings entry stays hidden.
- Read and write access to the key's `/dev/hidraw*`. The udev rules that come
  with libfido2 grant it to the logged-in user.
- The key must support `hmac-secret` and verify the user, either with built-in
  verification (fingerprint; Touch ID on PhoneKey) or with a FIDO PIN. A key
  with neither is refused; `fido2-token -S <device>` sets a PIN.

## How it works

Enrolling (Settings → Security keys → Add security key):

1. The app checks the master password and derives the master key, as the PIN
   setup does.
2. It creates a non-discoverable ES256 credential on the key for the relying
   party `net.geraldhofbauer.passbubble.unlock`, with the `hmac-secret`
   extension and user verification. The key asks for the first confirmation.
3. An assertion with that credential and the salt returns the hmac-secret
   output, a 32-byte secret. The key asks for the second confirmation.
4. HKDF-SHA256 (salt `passbubble/security-key-unlock/v1`, info: the
   credential id) turns the secret into a 32-byte key. AES-256-GCM with that
   key wraps the master key.
5. Secure storage gets the record in `security_keys` (JSON list of `id`,
   `name`, `credential_id`, `wrapped`, `created_at`). The salt, 32 random
   bytes, goes to `security_key_salt` the first time and is shared by all
   keys of the device.

Unlocking: one assertion with every enrolled credential id in the allow list
and the shared salt. The key answers for the credential it holds; the app picks
that record, unwraps the master key and decrypts the private keys like a PIN
unlock. With several keys connected the app tries one after the other.

If a key wants its PIN (`FIDO_ERR_PIN_REQUIRED`), the app asks for it and
repeats the request. A wrong PIN asks again; the key counts the attempts and
blocks itself, so the app keeps no counter of its own. Unlike the app PIN
there is no "master password every N days" rule.

When the master password changes, the old master key no longer opens the
vault. The key still answers, the unwrap fails, and the app asks to remove the
key and add it again.

## Signals and libfido2

libfido2 waits for the key in `ppoll`. The Dart VM sends signals to its
threads (the profiler's `SIGPROF`), which interrupt that wait with `EINTR`;
libfido2 then gives up on CTAP2 during `fido_dev_open` and falls back to U2F,
which cannot do `hmac-secret`. The app therefore runs every libfido2 call on a
separate isolate with all signals blocked on that thread (`pthread_sigmask`)
and restores the mask afterwards. `fido_dev_set_sigmask` does not help here:
it only applies once the device is open.

## Testing against a real key

`test/manual/security_key_device_test.dart` is skipped in CI. With a key
connected:

    PB_REAL_FIDO=1 flutter test test/manual/security_key_device_test.dart

The key asks three times: create the credential, read the secret, read it with
another salt.
