import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:obscontrol_app/core/services/storage_service.dart';
import 'package:obscontrol_app/core/constants/app_theme.dart';
import 'package:obscontrol_app/providers/settings_provider.dart';
import 'package:obscontrol_app/ui/screens/barcode_scanner_screen.dart';
import 'package:obscontrol_app/ui/screens/connection_settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<StorageService> mountScanner(
    WidgetTester tester, {
    bool settings = false,
  }) async {
    final storage = StorageService(await SharedPreferences.getInstance());
    tester.view.physicalSize = const Size(400, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [storageServiceProvider.overrideWithValue(storage)],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: settings
              ? const Scaffold(body: ConnectionSettingsScreen())
              : const BarcodeScannerScreen(autoConnect: false),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return storage;
  }

  const capture = BarcodeCapture(
    barcodes: [
      Barcode(rawValue: 'unrelated text'),
      Barcode(rawValue: 'obsws://studio.local:4455?auth=test-value'),
    ],
  );

  testWidgets(
    'Scanner fits portrait and landscape and keeps gallery available',
    (tester) async {
      await mountScanner(tester);
      final camera = find.byType(MobileScanner);
      final instructions = find.text('Scan the OBS QR code');
      expect(find.text('QR scanner'), findsOneWidget);
      expect(find.byTooltip('Turn on flashlight'), findsOneWidget);
      expect(find.byTooltip('Switch camera'), findsOneWidget);
      expect(find.textContaining('Show Connect Info'), findsOneWidget);
      expect(
        tester.getRect(camera).bottom,
        lessThan(tester.getRect(instructions).top),
      );
      final frame = tester.widget<MobileScanner>(camera).scanWindow!;
      final center = tester.getSize(camera).center(Offset.zero);
      expect((frame.center - center).distance, lessThan(.001));
      expect(frame.width, frame.height);
      tester.view.physicalSize = const Size(740, 360);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(camera).right,
        lessThan(tester.getRect(instructions).left),
      );
      expect(find.text('Choose from gallery').hitTestable(), findsOneWidget);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/image_picker'),
        (_) async => null,
      );
      await tester.tap(find.text('Choose from gallery'));
      await tester.pumpAndSettle();
      expect(find.text('Enter manually'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Denied camera access leaves gallery and manual entry available',
    (tester) async {
      await mountScanner(tester);
      tester.view.physicalSize = const Size(320, 568);
      final camera = tester
          .widget<MobileScanner>(find.byType(MobileScanner))
          .controller!;
      camera.value = const MobileScannerState.uninitialized().copyWith(
        isInitialized: true,
        error: const MobileScannerException(
          errorCode: MobileScannerErrorCode.permissionDenied,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Camera access is off'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      expect(find.byType(ScanWindowOverlay), findsNothing);
      await tester.ensureVisible(find.text('Enter manually'));
      await tester.pumpAndSettle();
      expect(find.text('Choose from gallery').hitTestable(), findsOneWidget);
      expect(find.text('Enter manually').hitTestable(), findsOneWidget);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/image_picker'),
        (_) async => '/photo.png',
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('dev.steenbakker.mobile_scanner/scanner/method'),
        (call) async => call.method == 'analyzeImage'
            ? {
                'data': [
                  {'rawValue': 'obsws://studio.local:4455'},
                ],
              }
            : null,
      );
      await tester.tap(find.text('Choose from gallery'));
      await tester.pumpAndSettle();
      expect(find.text('Review connection'), findsOneWidget);
      expect(find.text('studio.local'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Scanner handles invalid and repeated codes and masks the password',
    (tester) async {
      await mountScanner(tester);
      final detect = tester
          .widget<MobileScanner>(find.byType(MobileScanner))
          .onDetect!;
      detect(
        const BarcodeCapture(barcodes: [Barcode(rawValue: 'invalid content')]),
      );
      await tester.pump();
      expect(find.textContaining('No OBS connection found'), findsOneWidget);
      detect(capture);
      detect(capture);
      await tester.pumpAndSettle();
      expect(find.text('Review connection'), findsOneWidget);
      expect(find.text('studio.local'), findsOneWidget);
      expect(find.text('test-value'), findsNothing);
      await tester.tap(find.byTooltip('Show password'));
      await tester.pumpAndSettle();
      expect(find.text('test-value'), findsOneWidget);
      await tester.tap(find.text('Rescan'));
      await tester.pumpAndSettle();
      expect(find.text('Review connection'), findsNothing);
      expect(find.textContaining('No OBS connection found'), findsNothing);
      detect(capture);
      await tester.pumpAndSettle();
      expect(find.text('Review connection'), findsOneWidget);
      expect(find.text('test-value'), findsNothing);
    },
  );

  testWidgets(
    'ConnectionSettingsScreen supports scanning in Connect and Add profile',
    (WidgetTester tester) async {
      final storage = await mountScanner(tester, settings: true);
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(find.text('Scan OBS QR code'), findsOneWidget);
      await tester.tap(find.text('Scan OBS QR code'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enter manually'));
      await tester.pumpAndSettle();
      expect(find.text('Quick Connect'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add profile'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Scan OBS QR code'));
      await tester.pumpAndSettle();
      tester.widget<MobileScanner>(find.byType(MobileScanner)).onDetect!(
        capture,
      );
      await tester.pumpAndSettle();
      expect(find.text('Save as default profile'), findsNothing);
      await tester.tap(find.text('Use details'));
      await tester.pumpAndSettle();
      expect(storage.loadProfiles(), isEmpty);
      expect(find.text('studio.local'), findsOneWidget);
      await tester.tap(find.text('Save profile'));
      await tester.pumpAndSettle();
      expect(storage.loadProfiles().single.host, 'studio.local');
    },
  );
}
