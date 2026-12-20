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

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The window controls of the Linux runner (`linux/runner/my_application.cc`).
class DesktopWindow {
  const DesktopWindow();

  static const _channel =
      MethodChannel('net.geraldhofbauer.passbubble/window');

  /// Shows the window and asks for focus. [activationToken] comes from the
  /// tray host and lets the compositor hand focus over.
  Future<void> show({String? activationToken}) =>
      _channel.invokeMethod('show', activationToken);

  Future<void> hide() => _channel.invokeMethod('hide');

  /// While on, closing the window hides it instead of ending the app.
  Future<void> setHideOnClose(bool value) =>
      _channel.invokeMethod('setHideOnClose', value);

  Future<void> quit() => _channel.invokeMethod('quit');

  /// Shrinks the window to the quick search size and brings it up. Returns
  /// whether the window was on screen before. The full size is kept for
  /// [leaveCompact]; calling this again while compact only raises it.
  Future<bool> showCompact({String? activationToken}) async =>
      await _channel.invokeMethod<bool>('showCompact', activationToken) ?? false;

  /// Gives the window its full size back, and [exit] says what happens to it.
  Future<void> leaveCompact(CompactExit exit) =>
      _channel.invokeMethod('leaveCompact', exit.name);

  /// Registers the runner's calls into Dart: [onQuickSearch] when a second
  /// launch asks for the quick search (`--quick-search`), [onCompactClosed]
  /// when the compact window was closed with its close button (the runner has
  /// already restored and hidden it). Nulls remove the handler.
  void setQuickSearchHandlers({
    void Function()? onQuickSearch,
    void Function()? onCompactClosed,
  }) {
    if (onQuickSearch == null && onCompactClosed == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'quickSearch':
          onQuickSearch?.call();
        case 'compactClosed':
          onCompactClosed?.call();
      }
      return null;
    });
  }
}

/// What the window does when it leaves the quick search size.
enum CompactExit {
  /// Stays on screen (an entry was opened).
  show,

  /// Goes to the tray, as it was before.
  hide,

  /// Is minimised: it was open before, and the app the user came from gets
  /// the focus back.
  minimize,
}

/// The arguments the app was started with (see `main`), e.g. `--quick-search`.
List<String> launchArguments = const [];

final desktopWindowProvider =
    Provider<DesktopWindow>((_) => const DesktopWindow());
