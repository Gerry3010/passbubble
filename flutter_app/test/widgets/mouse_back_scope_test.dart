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

// The mouse's back side button goes back like the system back button.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:passbubble/core/desktop/mouse_back_scope.dart';

Future<GoRouter> _app(WidgetTester tester, {bool guarded = false}) async {
  final router = GoRouter(routes: [
    GoRoute(
      path: '/',
      builder: (_, _) => const Scaffold(body: Text('list')),
      routes: [
        GoRoute(
          path: 'entry',
          builder: (context, _) => Scaffold(
            body: PopScope(
              canPop: !guarded,
              child: TextButton(
                onPressed: () => showDialog<void>(
                    context: context, builder: (_) => const Text('dialog')),
                child: const Text('entry'),
              ),
            ),
          ),
        ),
      ],
    ),
  ]);
  await tester.pumpWidget(
      MouseBackScope(router: router, child: MaterialApp.router(routerConfig: router)));
  router.go('/entry');
  await tester.pumpAndSettle();
  return router;
}

Future<void> _click(WidgetTester tester, int buttons) async {
  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse, buttons: buttons);
  await gesture.down(tester.getCenter(find.byType(Scaffold).last));
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the back button leaves the page', (tester) async {
    await _app(tester);
    await _click(tester, kBackMouseButton);
    expect(find.text('list'), findsOneWidget);
    expect(find.text('entry'), findsNothing);
  });

  testWidgets('with a dialog open, the back button closes only the dialog', (tester) async {
    await _app(tester);
    await tester.tap(find.text('entry'));
    await tester.pumpAndSettle();
    expect(find.text('dialog'), findsOneWidget);

    await _click(tester, kBackMouseButton);
    expect(find.text('dialog'), findsNothing);
    expect(find.text('entry'), findsOneWidget);
  });

  testWidgets('a page that guards its changes stays', (tester) async {
    await _app(tester, guarded: true);
    await _click(tester, kBackMouseButton);
    expect(find.text('entry'), findsOneWidget);
  });

  testWidgets('other buttons do nothing', (tester) async {
    await _app(tester);
    await _click(tester, kForwardMouseButton);
    await _click(tester, kSecondaryMouseButton);
    expect(find.text('entry'), findsOneWidget);
  });
}
