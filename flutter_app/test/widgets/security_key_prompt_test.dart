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

// A key that wants its PIN gets it from a dialog, and the call runs again.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:passbubble/core/securitykey/security_key.dart';
import 'package:passbubble/features/auth/security_key_prompt.dart';

void main() {
  Future<BuildContext> host(WidgetTester tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      }),
    ));
    return ctx;
  }

  Future<String> keyWithPin(String? pin) async {
    if (pin == null) throw const SecurityKeyException(SecurityKeyError.pinRequired);
    if (pin != '4711') throw const SecurityKeyException(SecurityKeyError.pinInvalid);
    return 'unlocked';
  }

  testWidgets('asks for the PIN, again after a wrong one, then runs with it',
      (tester) async {
    final ctx = await host(tester);
    final result = withSecurityKeyPin(ctx, keyWithPin);
    await tester.pumpAndSettle();
    expect(find.text('Your security key asks for its PIN.'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('security-key-pin')), '1234');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Wrong PIN'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('security-key-pin')), '4711');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(await result, 'unlocked');
  });

  testWidgets('cancelling the PIN dialog gives null', (tester) async {
    final ctx = await host(tester);
    final result = withSecurityKeyPin(ctx, keyWithPin);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await result, isNull);
  });

  testWidgets('other key errors go to the caller', (tester) async {
    final ctx = await host(tester);
    await expectLater(
      withSecurityKeyPin<String>(
          ctx, (_) async => throw const SecurityKeyException(SecurityKeyError.cancelled)),
      throwsA(isA<SecurityKeyException>()),
    );
  });
}
