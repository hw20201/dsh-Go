// The open-source licences page: every bundled third-party notice is registered once,
// with the copyright line and licence THIRD_PARTY_NOTICES.md gives it.

import 'dart:io';

import 'package:dsh_app/ui/common/third_party_licenses.dart';
import 'package:dsh_app/ui/settings/font_licenses.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Package name → a line its entry must carry, also found in THIRD_PARTY_NOTICES.md.
const _expected = <String, String>{
  'PiPilot': 'Copyright (c) 2026 CikeSeven',
  'Unicode Character Database (15.0.0)': 'Copyright © 1991-2026 Unicode, Inc.',
  'DeepSeek Harness': 'Copyright (c) 2026 DeepSeek',
  'Phase': 'Copyright (c) 2026 CikeSeven',
  'DS Bot': 'Copyright 2026 Fei2411 and the DS Bot contributors',
  'ds-harness-remote': 'Copyright (c) 2026 DSH Remote contributors',
  'DSHA': 'Copyright (c) 2026 qiannianhuanxiang',
  'Libraries.dev': 'Copyright (c) 2026 Jakub Antalik',
  'Paper Shaders': 'Copyright (c) Paper Design, Inc.',
  'Shizuku-API': 'Copyright (c) 2021 RikkaW',
  'libadb-android': 'Copyright 2021 Muntashir Al-Islam',
  'spake2-android': 'Copyright 2021 Muntashir Al-Islam',
  'Conscrypt': 'Copyright 2016 The Android Open Source Project',
  'Bouncy Castle': 'Copyright (c) 2000-2023 The Legion of the Bouncy Castle Inc.',
  'XZ for Java': 'Copyright (C) The XZ for Java authors and contributors',
  'AndroidX WebKit': 'The Android Open Source Project',
  'AndroidX Media3': 'The Android Open Source Project',
  'ONNX Runtime': 'Copyright (c) Microsoft Corporation',
  'Phosphor Icons': 'Copyright (c) 2023 Phosphor Icons',
  'Material Icons': 'Google',
  'JetBrains Mono': 'Copyright 2020 The JetBrains Mono Project Authors',

  'Streaming Zipformer zh-en (sherpa-onnx)': 'csukuangfj/sherpa-onnx-streaming-zipformer-bilingual-zh-en-2023-02-20',
};

const _mit = 'Permission is hereby granted, free of charge';
const _apache = 'Apache License\n                           Version 2.0, January 2004';
const _lgpl = 'GNU LESSER GENERAL PUBLIC LICENSE\n                       Version 3, 29 June 2007';
const _gpl = 'GNU GENERAL PUBLIC LICENSE\n                       Version 3, 29 June 2007';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<LicenseEntryWithLineBreaks> entries;

  setUpAll(() async {
    LicenseRegistry.reset();
    registerThirdPartyLicenses();
    registerFontLicenses();
    entries = (await LicenseRegistry.licenses.toList()).cast<LicenseEntryWithLineBreaks>();
  });
  tearDownAll(LicenseRegistry.reset);

  String textOf(String package) => entries.singleWhere((e) => e.packages.contains(package)).text;

  group('on HarmonyOS', () {
    late List<LicenseEntryWithLineBreaks> harmony;
    const gradle = [
      'Shizuku-API',
      'libadb-android',
      'spake2-android',
      'Conscrypt',
      'Bouncy Castle',
      'XZ for Java',
      'AndroidX WebKit',
      'AndroidX Media3',
      'ONNX Runtime',
      'Streaming Zipformer zh-en (sherpa-onnx)',
    ];

    setUp(() async {
      LicenseRegistry.reset();
      registerThirdPartyLicenses(os: 'ohos');
      harmony = (await LicenseRegistry.licenses.toList()).cast<LicenseEntryWithLineBreaks>();
    });
    tearDown(() async {
      LicenseRegistry.reset();
      registerThirdPartyLicenses();
      registerFontLicenses();
    });

    test('what Gradle bundles for the APK isn\'t listed, and what the HAP carries is', () {
      final names = {for (final entry in harmony) ...entry.packages};
      for (final name in gradle) {
        expect(names, isNot(contains(name)), reason: name);
      }
      expect(
        names,
        containsAll(['Node.js', 'HarmonyOS runtime packages', 'DS Bot', 'Libraries.dev', 'Phosphor Icons']),
      );
    });

    test('Node says whose it is and its terms; each package once', () {
      final node = harmony.singleWhere((e) => e.packages.contains('Node.js')).text;
      expect(node, contains('Copyright Node.js contributors'));
      expect(node, contains(_mit));
      final names = [for (final entry in harmony) ...entry.packages];
      expect(names.toSet(), hasLength(names.length));
    });

    test('the packages\' texts it points at are in the source', () {
      final runtime = harmony.singleWhere((e) => e.packages.contains('HarmonyOS runtime packages')).text;
      expect(runtime, contains('runtime/ohos/licenses/texts'));
      expect(Directory('../runtime/ohos/licenses/texts').existsSync(), isTrue);
    });
  });

  test('each package is registered exactly once', () {
    final names = [for (final entry in entries) ...entry.packages];
    final repeated = {
      for (final name in names)
        if (names.where((n) => n == name).length > 1) name,
    };
    expect(repeated, isEmpty);
  });

  test('every bundled third-party notice is listed', () {
    final names = {for (final entry in entries) ...entry.packages};
    expect(names, _expected.keys.toSet());
  });

  test('attribution and identity lines agree with THIRD_PARTY_NOTICES.md', () {
    final notices = File('../THIRD_PARTY_NOTICES.md').readAsStringSync();
    for (final MapEntry(key: package, value: line) in _expected.entries) {
      expect(textOf(package), contains(line), reason: package);
      expect(notices, contains(line), reason: package);
    }
  });

  test('each entry carries its own licence text', () {
    for (final package in [
      'PiPilot',
      'DeepSeek Harness',
      'ds-harness-remote',
      'DSHA',
      'Shizuku-API',
      'ONNX Runtime',
      'Phosphor Icons',
    ]) {
      expect(textOf(package), contains(_mit), reason: package);
      expect(textOf(package), isNot(contains('Apache License')), reason: package);
    }
    for (final package in [
      'DS Bot',
      'libadb-android',
      'Conscrypt',
      'AndroidX WebKit',
      'AndroidX Media3',
      'Streaming Zipformer zh-en (sherpa-onnx)',
      'Material Icons',
    ]) {
      expect(textOf(package), contains(_apache), reason: package);
    }
    expect(textOf('spake2-android'), allOf(contains(_lgpl), contains(_gpl)));
    expect(
      textOf('Phase'),
      allOf(contains("with the author's permission"), contains('Copyright (c) 2026 CikeSeven'), contains(_mit)),
    );
    expect(textOf('Bouncy Castle'), contains(_mit));
    expect(textOf('XZ for Java'), contains('Permission to use, copy, modify, and/or distribute'));
    expect(textOf('JetBrains Mono'), contains('SIL OPEN FONT LICENSE Version 1.1'));
    expect(textOf('Unicode Character Database (15.0.0)'), File('tool/unicode-15.0-LICENSE.txt').readAsStringSync());

  });
}
