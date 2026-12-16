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
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:w3b11br3/features/app_update/data/metadata/catalogue_codec.dart';
import 'package:w3b11br3/features/app_update/data/metadata/catalogue_reader.dart';
import 'package:w3b11br3/features/app_update/data/metadata/freshness_guard.dart';
import 'package:w3b11br3/features/app_update/data/metadata/signed_envelope.dart';
import 'package:w3b11br3/features/app_update/data/metadata/trusted_metadata_keys.dart';
import 'package:w3b11br3/features/app_update/domain/entities/installed_build_info.dart';
import 'package:w3b11br3/features/app_update/domain/entities/release_metadata.dart';
import 'package:w3b11br3/features/app_update/domain/services/artifact_selector.dart';

import '../fixtures.dart';

/// Catalogues produced by the updates repository's
/// `tools/update_catalogue.py` (holly-h4rt/w3b11br3-updates), signed with a test
/// key, so the app and the tool are checked against each other (plan 9.2).
/// Regenerate them with the tool when its output format changes.
const _fixtures = 'test/features/app_update/data/fixtures/tool';

final _toolTestKey = TrustedMetadataKey(
  keyId: 'wl-meta-test',
  ed25519PublicKeyBase64: 'xdzJVL0yObGKog55eNWwHTClSN+Ha9rMvwK1+1vZmTc=',
);

Future<AcceptedCatalogue> _read(
  List<int> bytes,
  String packageId, {
  List<TrustedMetadataKey>? keys,
}) => CatalogueReader(
  verifier: SignedEnvelopeVerifier(keys ?? [_toolTestKey]),
  codec: CatalogueCodec(packageId: packageId),
).read(bytes);

void main() {
  test('the stable catalogue verifies and decodes', () async {
    final accepted = await _read(
      File('$_fixtures/eu.w3b11br3.gecko.catalogue.json').readAsBytesSync(),
      'eu.w3b11br3.gecko',
    );
    final c = accepted.catalogue;
    expect(c.revision, 1);
    expect(c.issuedAt, DateTime.utc(2026, 12, 1, 6));
    expect(c.expiresAt, DateTime.utc(2026, 12, 31, 6));
    expect(c.releases.map((r) => r.releaseId), ['v0.50.0', 'v0.49.0']);

    final newest = c.releases.first;
    expect(newest.logicalReleaseSequence, 47);
    expect(newest.security, SecurityClassification.fixesIncluded);
    expect(newest.targets, hasLength(7));
    expect(
      newest.releaseNotes.url,
      Uri.parse('https://github.com/holly-h4rt/w3b11br3/releases/tag/v0.50.0'),
    );
    expect(newest.releaseNotes.summary, {
      'en': '- New layout editor\n- Fixes',
      'de': '- Neuer Layout-Editor\n- Fehlerbehebungen',
    });

    expect(c.advisories.single.id, 'WL-2026-001');
    expect(c.advisories.single.severity, AdvisorySeverity.high);
    expect(c.advisories.single.introducedInSequence, 31);
    expect(c.advisories.single.fixedInSequence, 47);

    // The GitHub selector finds this build's target in it.
    final selection = const ArtifactSelector().selectGithub(
      c,
      installedBuild(),
    );
    expect(selection, isA<TargetSelected>());
    final target = (selection as TargetSelected).target;
    expect(target.id, 'v0.50.0/github/stable/skia/arm64-v8a');
    expect(target.versionCode, 473);
    expect(target.artifact!.url.path, startsWith('/holly-h4rt/w3b11br3/'));

    // And it is fresh for a build made before it was issued.
    expect(
      FreshnessGuard(buildTime: DateTime.utc(2026, 11, 30)).check(
        candidate: accepted,
        accepted: null,
        deviceNow: DateTime.utc(2026, 12, 2),
      ),
      isNull,
    );
  });

  test(
    'the alpha catalogue verifies and is for the alpha package only',
    () async {
      final bytes = File(
        '$_fixtures/eu.w3b11br3.gecko.alpha.catalogue.json',
      ).readAsBytesSync();
      final accepted = await _read(bytes, 'eu.w3b11br3.gecko.alpha');
      final release = accepted.catalogue.releases.single;
      expect(release.releaseId, 'v0.51.0-alpha-1');
      expect(release.targets.map((t) => t.track).toSet(), {ReleaseTrack.alpha});
      expect(release.targets.map((t) => t.distribution).toSet(), {
        Distribution.github,
      });

      await expectLater(_read(bytes, 'eu.w3b11br3.gecko'), throwsA(anything));
    },
  );

  test('a catalogue signed by an untrusted key is rejected', () async {
    await expectLater(
      _read(
        File('$_fixtures/eu.w3b11br3.gecko.catalogue.json').readAsBytesSync(),
        'eu.w3b11br3.gecko',
        keys: productionMetadataKeys,
      ),
      throwsA(anything),
    );
  });

  test('no compiled key ID is also listed as retired', () {
    // A trusted ID in the retired list would turn a damaged stored copy
    // signed by it into a fresh start.
    expect(
      productionMetadataKeys
          .map((k) => k.keyId)
          .toSet()
          .intersection(retiredMetadataKeyIds),
      isEmpty,
    );
  });

  // The offline key's recovery drill (plan 5.4): a catalogue re-signed with
  // the offline key alone must verify against the keys this build compiles.
  //   W3B11BR3_DRILL_CATALOGUE=/path/drill.json flutter test <this file>
  final drill = Platform.environment['W3B11BR3_DRILL_CATALOGUE'];
  test(
    'drill: the given catalogue verifies against the compiled keys',
    () async {
      final bytes = File(drill!).readAsBytesSync();
      final envelope = await SignedEnvelopeVerifier(
        productionMetadataKeys,
      ).verify(bytes);
      // ignore: avoid_print
      print('verified by ${envelope.keyIds}');
      final packageId = drill.contains('alpha')
          ? 'eu.w3b11br3.gecko.alpha'
          : 'eu.w3b11br3.gecko';
      await _read(bytes, packageId, keys: productionMetadataKeys);
    },
    skip: drill == null ? 'set W3B11BR3_DRILL_CATALOGUE to run' : false,
  );
}
