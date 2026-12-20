import '../../l10n/l10n.dart';

/// A short, localized "how long ago" for a past time: `刚刚`, `3 分钟前`,
/// `昨天`, a date within this year, or the full date.
String agoText(DateTime? at, {DateTime? now}) {
  if (at == null) return '';
  final current = now ?? DateTime.now();
  final d = current.difference(at);
  if (d.inSeconds < 60) return appL10n.remoteForumJustNow;
  if (d.inMinutes < 60) return appL10n.remoteForumMinutesAgo(d.inMinutes);
  if (d.inHours < 24) return appL10n.remoteForumHoursAgo(d.inHours);
  if (d.inHours < 48) return appL10n.commonYesterday;
  if (d.inDays < 30) return appL10n.remoteForumDaysAgo(d.inDays);
  if (at.year == current.year) return appL10n.monthDay(at);
  return appL10n.remoteForumYearDate(at.year, at.month.toString(), at.day);
}
