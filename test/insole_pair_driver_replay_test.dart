// Step 1 regression test (spec section 14): "move the insole code behind
// InsolePairDriver with no behaviour change. Replay saved session files
// and check the RecordSummary is identical before and after."
//
// Builds a synthetic multi-frame BLE byte stream (same encoding as
// insole_frame_parser_test.dart), decodes it two ways -- (a) a bare
// InsoleFrameParser, exactly how the old inline BleProvider._onData code
// did it, and (b) InsolePairDriver.debugFeedBytes, the new code path --
// and checks the resulting RecordSummary is identical either way.
import 'package:flutter_test/flutter_test.dart';
import 'package:solesync/devices/insole_pair/insole_pair_driver.dart';
import 'package:solesync/models/foot_line_data.dart';
import 'package:solesync/models/foot_point_layout.dart';
import 'package:solesync/models/pressure_frame.dart';
import 'package:solesync/models/record_summary.dart';
import 'package:solesync/services/insole_frame_parser.dart';

String _wireWord(int value) {
  final hex = value.toRadixString(16).padLeft(4, '0');
  return hex.substring(2, 4) + hex.substring(0, 2);
}

List<int> _hexToBytes(String hex) {
  final bytes = <int>[];
  for (var i = 0; i < hex.length; i += 2) {
    bytes.add(int.parse(hex.substring(i, i + 2), radix: 16));
  }
  return bytes;
}

/// One frame's 39 raw sensor words, split into header/middle/footer chunks
/// exactly as the insole sends them over 3 notifications.
List<List<int>> _frameChunks(int seed) {
  final raw = List.generate(39, (i) => 150 + ((seed + i) % 12) * 40);
  final words = raw.map(_wireWord).join();
  return [
    _hexToBytes('55aa${words.substring(0, 40)}'),
    _hexToBytes(words.substring(40, 80)),
    _hexToBytes('${words.substring(80)}ddcc'),
  ];
}

/// A short synthetic session: enough accepted frames (3 submitted frames
/// per 1 accepted, per the parser's throttle) to exercise step/cadence/
/// footprint computation, not just a single sample.
List<List<List<int>>> _sessionChunks({int frameCount = 45}) =>
    List.generate(frameCount, _frameChunks);

RecordSummary _replayWithBareParser(List<List<List<int>>> session) {
  final parser = InsoleFrameParser();
  final frames = <PressureFrame>[];
  var timeMs = 0;
  for (final chunks in session) {
    for (final chunk in chunks) {
      final frame = parser.feed(chunk);
      if (frame != null) {
        frames.add(PressureFrame(time: timeMs, item: frame.grid));
        timeMs += 100;
      }
    }
  }
  final line = FootLineData.fromFrames(frames, FootPointLayout.left);
  final rightLine = FootLineData.fromFrames(frames, FootPointLayout.right);
  return RecordSummary.compute(
    details: frames,
    line: line,
    rightLine: rightLine,
    elapsedSeconds: (timeMs / 1000).round(),
  );
}

RecordSummary _replayWithDriver(List<List<List<int>>> session) {
  final driver = InsolePairDriver();
  final frames = <PressureFrame>[];
  var timeMs = 0;
  driver.onFrame = (frame) {
    frames.add(PressureFrame(time: timeMs, item: frame.grid));
    timeMs += 100;
  };
  for (final chunks in session) {
    for (final chunk in chunks) {
      driver.debugFeedBytes(chunk);
    }
  }
  final line = FootLineData.fromFrames(frames, FootPointLayout.left);
  final rightLine = FootLineData.fromFrames(frames, FootPointLayout.right);
  return RecordSummary.compute(
    details: frames,
    line: line,
    rightLine: rightLine,
    elapsedSeconds: (timeMs / 1000).round(),
  );
}

void main() {
  test('InsolePairDriver decodes a replayed session identically to the pre-refactor code path', () {
    final session = _sessionChunks();

    final before = _replayWithBareParser(session);
    final after = _replayWithDriver(session);

    expect(after.toJson(), before.toJson());
  });
}
