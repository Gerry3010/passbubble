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

// The job detail sheet lists the entries an import created or overwrote and
// opens each one.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:passbubble/core/jobs/local_job.dart';
import 'package:passbubble/features/manage/job_detail_sheet.dart';

LocalJob _job({List<JobEntryRef> entries = const []}) => LocalJob(
      id: 'j1',
      type: 'import',
      format: 'cxf',
      state: JobState.completed,
      createdAt: DateTime(2026, 12, 18),
      totalItems: 2,
      processedItems: 2,
      createdItems: 1,
      updatedItems: 1,
      entries: entries,
    );

Future<GoRouter> _open(WidgetTester tester, LocalJob job) async {
  final router = GoRouter(routes: [
    GoRoute(
      path: '/',
      builder: (_, _) => Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showJobDetailSheet(context, job),
            child: const Text('open'),
          ),
        ),
      ),
    ),
    GoRoute(
      path: '/entries/:id',
      builder: (_, state) => Scaffold(body: Text('entry ${state.pathParameters['id']}')),
    ),
  ]);
  await tester.pumpWidget(ProviderScope(child: MaterialApp.router(routerConfig: router)));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return router;
}

void main() {
  testWidgets('a tap on a listed entry closes the sheet and opens the entry',
      (tester) async {
    final router = await _open(
        tester,
        _job(entries: const [
          JobEntryRef(id: 'e1', name: 'Mail', created: false),
          JobEntryRef(id: 'e2', name: 'Shop', created: true),
        ]));

    expect(find.text('Shop'), findsNothing, reason: 'the list starts collapsed');
    await tester.tap(find.text('Created and updated entries (2)'));
    await tester.pumpAndSettle();
    expect(find.text('Mail'), findsOneWidget);
    expect(find.text('Updated'), findsOneWidget);
    expect(find.text('Created'), findsOneWidget);

    await tester.tap(find.text('Shop'));
    await tester.pumpAndSettle();
    expect(find.text('entry e2'), findsOneWidget);
    expect(find.text('Created and updated entries (2)'), findsNothing,
        reason: 'the sheet is closed');

    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget, reason: 'back returns to where the sheet was');
  });

  testWidgets('no list without touched entries', (tester) async {
    await _open(tester, _job());
    expect(find.byKey(const ValueKey('job-entries')), findsNothing);
  });
}
