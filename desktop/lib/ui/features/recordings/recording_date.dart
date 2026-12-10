abstract final class RecordingDate {
  static const List<String> _months = [
    'января',
    'февраля',
    'марта',
    'апреля',
    'мая',
    'июня',
    'июля',
    'августа',
    'сентября',
    'октября',
    'ноября',
    'декабря',
  ];

  static DateTime day(DateTime value) {
    final DateTime local = value.toLocal();
    return DateTime(local.year, local.month, local.day);
  }

  static String date(DateTime value) {
    final DateTime local = value.toLocal();
    return '${local.day} ${_months[local.month - 1]} ${local.year}';
  }

  static String title(DateTime value) {
    final DateTime local = value.toLocal();
    final String hour = local.hour.toString().padLeft(2, '0');
    final String minute = local.minute.toString().padLeft(2, '0');
    return '${local.day} ${_months[local.month - 1]} · $hour:$minute';
  }

  static String group(DateTime value, DateTime now) {
    final DateTime today = day(now);
    final DateTime date = day(value);
    if (date == today) {
      return 'Сегодня';
    }
    // Календарный предыдущий день сохраняет смысл при смене летнего времени.
    if (date == DateTime(today.year, today.month, today.day - 1)) {
      return 'Вчера';
    }
    return RecordingDate.date(date);
  }
}
