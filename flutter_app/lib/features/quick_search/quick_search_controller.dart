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

// Quick search on the desktop: a compact window with a search field, opened
// from the tray or with `--quick-search` (a GNOME keyboard shortcut). It
// copies a user name, password or 2FA code, or opens the entry in the vault.
// There is only one Flutter window, so the main window shrinks for it and
// gets its size and page back afterwards.

import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_service.dart';
import '../../core/crypto/vault_crypto.dart';
import '../../core/desktop/desktop_window.dart';
import '../../core/router/router.dart';
import '../../core/util/entry_copy.dart';

/// The route of the quick search screen.
const quickSearchPath = '/quick';

/// Reads [field] of the entry [entryId], decrypting it just for this, or
/// returns null when the vault is locked or the entry has no such value.
typedef CopyFieldReader = Future<String?> Function(String entryId, CopyField field);

final copyFieldReaderProvider = Provider<CopyFieldReader>((ref) {
  return (entryId, field) async {
    final auth = ref.read(authServiceProvider);
    final privX = auth.privX25519;
    final privM = auth.privMLKEM;
    if (privX == null || privM == null) return null;
    final entry = await ref.read(apiClientProvider).getEntry(entryId);
    final encKey = entry.entryKey;
    if (encKey == null) return null;
    final dataKey = await VaultCrypto.decryptDataKey(encKey.encryptedKey, privX, privM);
    final data = await VaultCrypto.decryptEntryData(
        entry.encryptedData, Uint8List.fromList(dataKey));
    return copyValueOf(data, field, DateTime.now().millisecondsSinceEpoch);
  };
});

/// Whether the quick search is open, and the window's way in and out of it.
final quickSearchProvider =
    NotifierProvider<QuickSearchController, bool>(QuickSearchController.new);

class QuickSearchController extends Notifier<bool> {
  /// Whether the window was on screen before the quick search took it over.
  bool _wasVisible = false;

  /// The page to show again once the quick search is done.
  String _returnTo = '/entries';

  @override
  bool build() => false;

  bool get isOpen => state;

  /// Opens the quick search, or raises it when it is open already. Signed
  /// out, or with an entry form open, it only shows the window as it is, so
  /// nothing typed into the form is lost.
  Future<void> open({String? activationToken}) async {
    final window = ref.read(desktopWindowProvider);
    final router = ref.read(routerProvider);
    final current = router.routerDelegate.currentConfiguration.uri;
    final editing = current.path == '/entries/new' || current.path.endsWith('/edit');
    if (!ref.read(authStateProvider).isLoggedIn || (editing && !state)) {
      await window.show(activationToken: activationToken);
      return;
    }
    if (!state) {
      _returnTo = current.path == quickSearchPath ? '/entries' : current.toString();
      state = true;
      router.go(quickSearchPath);
      _wasVisible = await window.showCompact(activationToken: activationToken);
    } else {
      router.go(quickSearchPath);
      await window.showCompact(activationToken: activationToken);
    }
  }

  /// Takes over a window that the runner already opened compact because the
  /// app was started with `--quick-search`.
  void openAtLaunch() {
    if (state) return;
    _returnTo = '/entries';
    _wasVisible = false;
    state = true;
    ref.read(routerProvider).go(quickSearchPath);
  }

  /// Ends the quick search after a copy, Esc or a click elsewhere: the window
  /// gets out of the way, so the app the user came from has the focus again,
  /// and gets its size and page back.
  Future<void> dismiss() async {
    if (!state) return;
    state = false;
    await ref
        .read(desktopWindowProvider)
        .leaveCompact(_wasVisible ? CompactExit.minimize : CompactExit.hide);
    ref.read(routerProvider).go(_returnTo);
  }

  /// The runner closed the compact window (its close button) and gave it its
  /// full size back; only the page is left to restore.
  void closedByWindow() {
    if (!state) return;
    state = false;
    ref.read(routerProvider).go(_returnTo);
  }

  /// Ends the quick search by opening [entryId] in the full-size window.
  Future<void> openEntry(String entryId) async {
    if (!state) return;
    state = false;
    ref.read(routerProvider).go('/entries/$entryId');
    await ref.read(desktopWindowProvider).leaveCompact(CompactExit.show);
  }
}
