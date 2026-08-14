import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:screen_protector/screen_protector.dart';

/// Handles screenshot and screen-recording prevention/detection.
///
/// Platform reality check (important — don't oversell this to users):
///   - ANDROID: FLAG_SECURE fully BLOCKS both screenshots and screen
///     recording at the OS level. The screen renders black in a recording
///     or screenshot. This is a hard guarantee.
///   - iOS: Apple provides NO API to block screenshots outright. We can only
///     DETECT a screenshot after the fact (UIApplication
///     userDidTakeScreenshotNotification) and detect live screen recording
///     (UIScreen.capturedDidChangeNotification), then react — e.g. blur
///     content instantly and/or notify the other party in a chat.
///
/// Design accordingly: on iOS, treat this as "detect and respond" not
/// "prevent." Communicate that honestly in your app's security page.
class SecurityService {
  SecurityService._();
  static final SecurityService instance = SecurityService._();

  final StreamController<void> _screenshotController =
      StreamController<void>.broadcast();
  final StreamController<bool> _recordingController =
      StreamController<bool>.broadcast();

  /// Fires whenever a screenshot is detected (iOS: after the fact, Android:
  /// won't fire because it's blocked before it can happen).
  Stream<void> get onScreenshotDetected => _screenshotController.stream;

  /// Fires with true/false when screen recording starts/stops (iOS only).
  Stream<bool> get onRecordingStateChanged => _recordingController.stream;

  bool _initialized = false;

  /// Call once at app startup, before any UI is shown.
  Future<void> enableGlobalProtection() async {
    if (_initialized) return;
    _initialized = true;

    try {
      // Android: sets FLAG_SECURE on the window. Blocks screenshots,
      // recent-apps thumbnail capture, and screen recording entirely.
      // iOS: adds a secure overlay that blacks out content in the
      // recording/mirroring buffer for protected views.
      await ScreenProtector.protectDataLeakageOn();

      // iOS-only: listen for screenshot events (can't prevent, only react).
      ScreenProtector.addListener(
        () {
          // Screenshot was just taken.
          _screenshotController.add(null);
        },
        (isCaptured) {
          // Screen recording / mirroring / AirPlay state changed.
          _recordingController.add(isCaptured);
        },
      );
    } catch (e) {
      debugPrint('SecurityService: failed to enable protection: $e');
    }
  }

  /// Turn protection off — e.g. never, really. Kept only for completeness
  /// (some apps disable it on non-sensitive screens like Settings).
  Future<void> disableProtection() async {
    await ScreenProtector.protectDataLeakageOff();
  }

  /// Wrap a specific screen (e.g. a single chat) with extra protection if
  /// you don't want it applied globally. Prefer global for a chat app.
  Future<void> protectScreen() => ScreenProtector.protectDataLeakageOn();

  Future<void> unprotectScreen() => ScreenProtector.protectDataLeakageOff();

  void dispose() {
    _screenshotController.close();
    _recordingController.close();
  }
}
