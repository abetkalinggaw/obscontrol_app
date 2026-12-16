import 'package:flutter_test/flutter_test.dart';
import 'package:obscontrol_app/core/utils/upload_traffic_tracker.dart';

void main() {
  test('upload traffic follows byte counters over two-second windows', () {
    final tracker = UploadTrafficTracker();
    expect(tracker.sample(1000000, 100), isNull);
    expect(tracker.sample(1562500, 1100), isNull);
    expect(tracker.sample(2125000, 2100), 562500);
    expect(tracker.sample(2937500, 3100), 562500);
    expect(tracker.sample(3750000, 4100), 812500);
    expect(tracker.sample(3750000, 6100), 0);
  });

  test('resets and invalid counters never retain an old upload rate', () {
    final tracker = UploadTrafficTracker();
    tracker.sample(0, 0);
    expect(tracker.sample(1000000, 2000), 500000);
    expect(tracker.sample(10, 3000), isNull);
    expect(tracker.sample(1000010, 5000), 500000);
    tracker.reset();
    expect(tracker.sample(2000000, 6000), isNull);
    expect(tracker.sample(-1, 7000), isNull);
    expect(tracker.sample(1000000, 8000), isNull);
    expect(tracker.sample(2000000, 8000), isNull);
  });
}
