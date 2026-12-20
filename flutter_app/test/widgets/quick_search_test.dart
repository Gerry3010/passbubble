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

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:passbubble/core/api/api_client.dart';
import 'package:passbubble/core/api/models.dart';
import 'package:passbubble/core/auth/auth_service.dart';
import 'package:passbubble/core/desktop/desktop_window.dart';
import 'package:passbubble/core/router/router.dart';
import 'package:passbubble/core/util/entry_copy.dart';
import 'package:passbubble/features/entries/entries_list_screen.dart';
import 'package:passbubble/features/quick_search/quick_search_controller.dart';
import 'package:passbubble/features/quick_search/quick_search_scope.dart';
import 'package:passbubble/features/quick_search/quick_search_screen.dart';

class _UnlockedAuth extends AuthNotifier {
  _UnlockedAuth(super.svc) {
    state = const AuthState(isLoggedIn: true, isUnlocked: true, userId: 'u');
  }
}

class _FakeWindow implements DesktopWindow {
  _FakeWindow({this.wasVisible = false});

  final bool wasVisible;
  final calls = <String>[];
  void Function()? onQuickSearch;
  void Function()? onCompactClosed;

  @override
  Future<void> show({String? activationToken}) async =>
      calls.add('show ${activationToken ?? '-'}');

  @override
  Future<void> hide() async => calls.add('hide');

  @override
  Future<void> setHideOnClose(bool value) async {}

  @override
  Future<void> quit() async => calls.add('quit');

  @override
  Future<bool> showCompact({String? activationToken}) async {
    calls.add('showCompact ${activationToken ?? '-'}');
    return wasVisible;
  }

  @override
  Future<void> leaveCompact(CompactExit exit) async => calls.add('leaveCompact ${exit.name}');

  @override
  void setQuickSearchHandlers({
    void Function()? onQuickSearch,
    void Function()? onCompactClosed,
  }) {
    this.onQuickSearch = onQuickSearch;
    this.onCompactClosed = onCompactClosed;
  }
}

EntryResponse _entry(String id, String name,
        {String url = '', bool favorite = false, String type = 'password'}) =>
    EntryResponse(
      id: id,
      type: type,
      name: name,
      url: url,
      encryptedData: '',
      dataNonce: '',
      permission: 'owner',
      favorite: favorite,
      createdAt: '',
      updatedAt: '',
    );

final _entries = [
  _entry('e1', 'Neu IONOS', url: 'https://login.ionos.de'),
  _entry('e2', 'IONOS alt', url: 'https://ionos.de'),
  _entry('e3', 'Hetzner', favorite: true),
  _entry('e4', 'Recovery codes', type: 'note'),
];

final _index = SearchIndex(
  text: {'e1': 'gerry@example.org', 'e2': 'admin'},
  copy: {
    'e1': const EntryCopyInfo(username: 'gerry@example.org', hasPassword: true, hasTotp: true),
    'e2': const EntryCopyInfo(hasPassword: true),
    'e3': const EntryCopyInfo(username: 'root', hasPassword: true),
  },
);

class _Harness {
  _Harness(this.container, this.window, this.router, this.reads, this.clipboard);
  final ProviderContainer container;
  final _FakeWindow window;
  final GoRouter router;
  final List<String> reads;
  final List<String> clipboard;

  String get location => router.routerDelegate.currentConfiguration.uri.toString();
  bool get isOpen => container.read(quickSearchProvider);

  Future<void> open(WidgetTester tester) async {
    await container.read(quickSearchProvider.notifier).open(activationToken: 'tok');
    await tester.pumpAndSettle();
  }

  /// Names of the result rows, top to bottom.
  List<String> shown(WidgetTester tester) => [
        for (final tile in tester.widgetList<ListTile>(find.byType(ListTile)))
          for (final e in _entries)
            if (tile.key == ValueKey('quick-result-${e.id}')) e.name,
      ];
}

Future<_Harness> _pump(WidgetTester tester,
    {String start = '/entries', bool wasVisible = false}) async {
  FlutterSecureStorage.setMockInitialValues({});
  final window = _FakeWindow(wasVisible: wasVisible);
  final reads = <String>[];
  final clipboard = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform,
      (call) async {
    if (call.method == 'Clipboard.setData') {
      clipboard.add((call.arguments as Map)['text'] as String);
    }
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, null));

  final router = GoRouter(initialLocation: start, routes: [
    for (final path in ['/entries', '/entries/new', '/entries/:id'])
      GoRoute(path: path, builder: (_, s) => Scaffold(body: Text('page ${s.uri.path}'))),
    GoRoute(path: quickSearchPath, builder: (_, _) => const QuickSearchScreen()),
  ]);
  addTearDown(router.dispose);
  final container = ProviderContainer(overrides: [
    authStateProvider.overrideWith((ref) => _UnlockedAuth(AuthService(ApiClient()))),
    entriesProvider.overrideWith((ref) async => _entries),
    searchIndexProvider.overrideWith((ref) async => _index),
    routerProvider.overrideWithValue(router),
    desktopWindowProvider.overrideWithValue(window),
    copyFieldReaderProvider.overrideWithValue((id, field) async {
      reads.add('$id ${field.name}');
      return '${field.name} of $id';
    }),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp.router(
      routerConfig: router,
      builder: (_, child) => QuickSearchScope(child: child!),
    ),
  ));
  await tester.pumpAndSettle();
  return _Harness(container, window, router, reads, clipboard);
}

Future<void> _search(WidgetTester tester, String q) async {
  await tester.enterText(find.byKey(const ValueKey('quick-search-field')), q);
  await tester.pumpAndSettle();
}

List<String> _menuItems(WidgetTester tester) => tester
    .widgetList<MenuItemButton>(find.byType(MenuItemButton))
    .map((b) => ((b.child as Text).data)!)
    .toList();

final _linux = TargetPlatformVariant.only(TargetPlatform.linux);

void main() {
  testWidgets('opens compact over the page, finds words in any order',
      (tester) async {
    final h = await _pump(tester);
    await h.open(tester);
    expect(h.location, '/quick');
    expect(h.window.calls, ['showCompact tok']);
    // Favourites first, then by name.
    expect(h.shown(tester), ['Hetzner', 'IONOS alt', 'Neu IONOS', 'Recovery codes']);

    await _search(tester, 'ionos neu');
    expect(h.shown(tester), ['Neu IONOS']);
    await _search(tester, 'ionos  GERRY');
    expect(h.shown(tester), ['Neu IONOS'], reason: 'the user name comes from the index');
    await _search(tester, 'alt ionos');
    expect(h.shown(tester), ['IONOS alt']);
    await _search(tester, 'ionos hetzner');
    expect(h.shown(tester), isEmpty);
    expect(find.text('No entries found'), findsOneWidget);
  }, variant: _linux);

  testWidgets('the copy menu offers only what the entry has', (tester) async {
    final h = await _pump(tester);
    await h.open(tester);

    await tester.tap(find.byKey(const ValueKey('quick-copy-e1')));
    await tester.pumpAndSettle();
    expect(_menuItems(tester), ['Copy username', 'Copy password', 'Copy 2FA code']);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(MenuItemButton), findsNothing);
    expect(h.isOpen, isTrue, reason: 'Esc closes the menu first, not the window');

    await tester.tap(find.byKey(const ValueKey('quick-copy-e2')));
    await tester.pumpAndSettle();
    expect(_menuItems(tester), ['Copy password']);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    final noCopy = tester.widget<IconButton>(find.byKey(const ValueKey('quick-copy-e4')));
    expect(noCopy.onPressed, isNull, reason: 'a note has nothing to copy');
  }, variant: _linux);

  testWidgets('copying fills the clipboard, then the window gets out of the way',
      (tester) async {
    final h = await _pump(tester, start: '/entries/e3');
    await h.open(tester);
    await _search(tester, 'neu');
    await tester.tap(find.byKey(const ValueKey('quick-copy-e1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy 2FA code'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(h.reads, ['e1 totp']);
    expect(h.clipboard, ['totp of e1']);
    expect(find.text('2FA code copied'), findsOneWidget);
    expect(h.window.calls.last, 'showCompact tok', reason: 'still open to read the note');

    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(h.isOpen, isFalse);
    expect(h.window.calls.last, 'leaveCompact hide');
    expect(h.location, '/entries/e3', reason: 'the page from before comes back');
  }, variant: _linux);

  testWidgets('a window that was open before is minimised afterwards',
      (tester) async {
    final h = await _pump(tester, wasVisible: true);
    await h.open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(h.isOpen, isFalse);
    expect(h.window.calls.last, 'leaveCompact minimize');
    expect(h.location, '/entries');
  }, variant: _linux);

  testWidgets('keyboard: arrows pick, Enter opens the menu, Shift+Enter the entry',
      (tester) async {
    final h = await _pump(tester);
    await h.open(tester);
    await _search(tester, 'ionos');
    expect(h.shown(tester), ['IONOS alt', 'Neu IONOS']);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_menuItems(tester), ['Copy username', 'Copy password', 'Copy 2FA code'],
        reason: 'the second row, Neu IONOS, is selected');
    // The first item has the focus: Enter copies the user name.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(h.reads, ['e1 username']);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(h.isOpen, isFalse);

    await h.open(tester);
    await _search(tester, 'alt');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(h.isOpen, isFalse);
    expect(h.location, '/entries/e2');
    expect(h.window.calls.last, 'leaveCompact show');
  }, variant: _linux);

  testWidgets('"Open in vault" shows the entry in the full window', (tester) async {
    final h = await _pump(tester);
    await h.open(tester);
    await tester.tap(find.byKey(const ValueKey('quick-open-e3')));
    await tester.pumpAndSettle();
    expect(h.location, '/entries/e3');
    expect(h.window.calls.last, 'leaveCompact show');
    expect(h.isOpen, isFalse);
  }, variant: _linux);

  testWidgets('losing the focus ends it, like a click outside a popup',
      (tester) async {
    final h = await _pump(tester);
    await h.open(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(h.isOpen, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    expect(h.isOpen, isFalse);
    expect(h.window.calls.last, 'leaveCompact hide');
  }, variant: _linux);

  testWidgets('a second launch opens it; the close button ends it',
      (tester) async {
    final h = await _pump(tester, start: '/entries/e2');
    h.window.onQuickSearch!();
    await tester.pumpAndSettle();
    expect(h.isOpen, isTrue);
    expect(h.location, '/quick');

    h.window.onCompactClosed!();
    await tester.pumpAndSettle();
    expect(h.isOpen, isFalse);
    expect(h.location, '/entries/e2');
    expect(h.window.calls.where((c) => c.startsWith('leaveCompact')), isEmpty,
        reason: 'the runner restored the window itself');
  }, variant: _linux);

  testWidgets('an open entry form stays put; the window just comes back',
      (tester) async {
    final h = await _pump(tester, start: '/entries/new');
    await h.open(tester);
    expect(h.isOpen, isFalse);
    expect(h.location, '/entries/new');
    expect(h.window.calls, ['show tok']);
  }, variant: _linux);

  test('results: #tags filter, favourites first, then by name', () {
    final index = SearchIndex(tags: {
      'e1': ['work'],
      'e3': ['work'],
    });
    expect(quickSearchResults(_entries, index, '#work').map((e) => e.name),
        ['Hetzner', 'Neu IONOS']);
    expect(quickSearchResults(_entries, index, '').map((e) => e.name),
        ['Hetzner', 'IONOS alt', 'Neu IONOS', 'Recovery codes']);
  });
}
