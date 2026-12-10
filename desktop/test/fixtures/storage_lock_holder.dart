import 'dart:convert';
import 'dart:io';

import 'package:veles_desktop/data/services/storage/storage_lock.dart';

Future<void> main(List<String> arguments) async {
  final StorageLock lock = await StorageLock.acquire(File(arguments.single));
  try {
    stdout.writeln('locked');
    await stdin.transform(utf8.decoder).first;
  } finally {
    await lock.release();
  }
}
