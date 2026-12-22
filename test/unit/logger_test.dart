import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/services/logger.dart';

void main() {
  test('rotates past 2 MB while running without losing lines', () async {
    final dir = await Directory.systemTemp.createTemp('pos_logger');
    addTearDown(() async {
      log.close();
      await dir.delete(recursive: true);
    });
    await log.init(dir);

    // ~3 MB of log lines: crosses the 2 MB limit once. (Values are
    // identifier-sized: longer text is replaced by its length.)
    const lines = 13000;
    final payload = 'x' * 60;
    for (var i = 0; i < lines; i++) {
      log.info('line', {'n': i, 'a': payload, 'b': payload, 'c': payload});
    }
    await log.flush();

    final current = File(p.join(dir.path, 'personal_os.log'));
    final rotated = File(p.join(dir.path, 'personal_os.1.log'));
    expect(rotated.existsSync(), isTrue, reason: 'rotated while running');
    expect(current.lengthSync(), lessThan(2 * 1024 * 1024));

    final written = [
      ...rotated.readAsLinesSync(),
      ...current.readAsLinesSync(),
    ].where((l) => l.contains('"msg":"line"')).length;
    expect(written, lines, reason: 'no line dropped across the rotation');
  });
}
