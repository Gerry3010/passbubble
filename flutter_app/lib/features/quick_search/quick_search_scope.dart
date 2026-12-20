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

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/desktop/desktop_window.dart';
import 'quick_search_controller.dart';

/// Platforms with the compact quick search window: the Linux runner only.
bool get quickSearchSupported =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

/// Hooks the quick search up to the runner: second launches with
/// `--quick-search`, a start with that flag, Esc, and the window losing the
/// focus, which ends the quick search like a click outside a popup.
///
/// Sits in `MaterialApp.builder`, below the app's default shortcuts, so its
/// Esc comes first while the quick search is open; dialogs and menus inside
/// the pages still handle their own Esc before it.
class QuickSearchScope extends ConsumerStatefulWidget {
  const QuickSearchScope({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<QuickSearchScope> createState() => _QuickSearchScopeState();
}

class _QuickSearchScopeState extends ConsumerState<QuickSearchScope> {
  AppLifecycleListener? _lifecycle;

  /// Whether the window had the focus since the quick search opened; only
  /// losing it after that ends the quick search.
  bool _hadFocus = false;

  @override
  void initState() {
    super.initState();
    if (!quickSearchSupported) return;
    final controller = ref.read(quickSearchProvider.notifier);
    ref.read(desktopWindowProvider).setQuickSearchHandlers(
          onQuickSearch: () => controller.open(),
          onCompactClosed: controller.closedByWindow,
        );
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
    if (launchArguments.contains('--quick-search')) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) controller.openAtLaunch();
      });
    }
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    if (quickSearchSupported) {
      ref.read(desktopWindowProvider).setQuickSearchHandlers();
    }
    super.dispose();
  }

  void _onLifecycle(AppLifecycleState state) {
    final controller = ref.read(quickSearchProvider.notifier);
    if (!controller.isOpen) {
      _hadFocus = false;
      return;
    }
    if (state == AppLifecycleState.resumed) {
      _hadFocus = true;
    } else if (_hadFocus &&
        (state == AppLifecycleState.inactive || state == AppLifecycleState.hidden)) {
      _hadFocus = false;
      controller.dismiss();
    }
  }

  @override
  Widget build(BuildContext context) {
    final open = ref.watch(quickSearchProvider);
    ref.listen(quickSearchProvider, (_, isOpen) {
      // A quick search that opens on a window which already has the focus
      // gets no "resumed" event; count the focus it has right now.
      if (isOpen) {
        _hadFocus =
            WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      }
    });
    return CallbackShortcuts(
      bindings: open
          ? {
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  ref.read(quickSearchProvider.notifier).dismiss(),
            }
          : const <ShortcutActivator, VoidCallback>{},
      child: widget.child,
    );
  }
}
