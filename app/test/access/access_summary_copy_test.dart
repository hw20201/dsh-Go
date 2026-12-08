// The first-run summary names where things live in 设置; the names must be
// the way there as the settings hub has it (系统权限 under 维护与帮助 and
// 语音输入 under 界面与偏好), in both languages (0.9.8 smoke 02w).

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/settings/index/spots.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final locale in [AppLocale.zhCN, AppLocale.en]) {
    test('summary paths follow the settings hub: ${locale.languageCode}', () {
      final l10n = lookupL10n(locale);
      String way(SettingsPageId id) => SettingsIndex.path(SettingsIndex.entry(id), l10n).join(' › ');
      final access = way(SettingsPageId.systemAccess);
      final voice = way(SettingsPageId.voice);
      expect(access, locale == AppLocale.en ? 'Settings › Maintenance and help › System permissions' : '设置 › 维护与帮助 › 系统权限');
      expect(voice, locale == AppLocale.en ? 'Settings › Interface and preferences › Voice input' : '设置 › 界面与偏好 › 语音输入');
      expect(l10n.accessSummaryMessage, contains(access));
      expect(l10n.accessVoiceDownload(241), contains(voice));
    });
  }
}
