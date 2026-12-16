/// Measures OBS stream upload in bytes per second over elapsed time.
class UploadTrafficTracker {
  int? _bytes;
  int? _timeMs;
  int? _uploadRate;

  void reset() {
    _bytes = null;
    _timeMs = null;
    _uploadRate = null;
  }

  int? sample(int bytes, int timeMs) {
    if (bytes < 0 || timeMs < 0) {
      reset();
      return null;
    }
    final previousBytes = _bytes;
    final previousTime = _timeMs;
    if (previousBytes == null ||
        previousTime == null ||
        bytes < previousBytes ||
        timeMs <= previousTime) {
      _bytes = bytes;
      _timeMs = timeMs;
      _uploadRate = null;
      return null;
    }
    // Average short upload bursts over two seconds.
    if (timeMs - previousTime >= 2000) {
      _uploadRate = ((bytes - previousBytes) * 1000 / (timeMs - previousTime))
          .round();
      _bytes = bytes;
      _timeMs = timeMs;
    }
    return _uploadRate;
  }
}
