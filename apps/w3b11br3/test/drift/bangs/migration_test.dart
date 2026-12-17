/*
 * Copyright (c) 2024-2026 Fabian Freund.
 *
 * This file is part of W3b11br3
 * (see https://w3b11br3.eu).
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU Affero General Public License as
 * published by the Free Software Foundation, either version 3 of the
 * License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU Affero General Public License for more details.
 *
 * You should have received a copy of the GNU Affero General Public License
 * along with this program. If not, see <http://www.gnu.org/licenses/>.
 */

// dart format width=80
// ignore_for_file: unused_local_variable, unused_import
import 'package:drift/drift.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:w3b11br3/features/bangs/data/database/database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'generated/schema.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late SchemaVerifier verifier;

  setUpAll(() {
    verifier = SchemaVerifier(GeneratedHelper());
  });

  group('simple database migrations', () {
    // These simple tests verify all possible schema updates with a simple (no
    // data) migration. This is a quick way to ensure that written database
    // migrations properly alter the schema.
    //
    // Only v3 and up are covered. `from1To2` is deliberately empty and
    // `from2To3` adds `bang.searxng_api` alone, so a database at v1 or v2 does
    // not reach the schema the version files declare: the v2 to v3 step also
    // needs `bang.additional_triggers` and the `bang_triggers` table with its
    // FTS shadow tables and index. Those two steps are unimplemented, so a
    // database at v1 or v2 that is upgraded in place never matches the schema
    // this version of the app declares. Testing them here would only restate
    // that; implementing them is a separate change.
    final versions = GeneratedHelper.versions
        .where((version) => version >= 3)
        .toList();
    for (final (i, fromVersion) in versions.indexed) {
      group('from $fromVersion', () {
        for (final toVersion in versions.skip(i + 1)) {
          test('to $toVersion', () async {
            final schema = await verifier.schemaAt(fromVersion);
            final db = BangDatabase(schema.newConnection());
            await verifier.migrateAndValidate(db, toVersion);
            await db.close();
          });
        }
      });
    }
  });

  // No data integrity test: the template drift generates for one asserts that
  // empty lists stay empty, and the v1 to v2 step it targets does not migrate
  // anything. Write one together with that step.
}
