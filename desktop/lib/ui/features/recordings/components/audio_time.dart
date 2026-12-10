String audioTime(int milliseconds) {
  final int seconds = milliseconds ~/ 1000;
  String two(int value) => value.toString().padLeft(2, '0');
  if (seconds >= 3600) {
    return '${seconds ~/ 3600}:${two(seconds ~/ 60 % 60)}:${two(seconds % 60)}';
  }
  return '${two(seconds ~/ 60)}:${two(seconds % 60)}';
}
