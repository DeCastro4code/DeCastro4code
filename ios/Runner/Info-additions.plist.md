# iOS Info.plist additions

Merge these keys into `ios/Runner/Info.plist` (generated when you run
`flutter create` — not included in this scaffold since it's a full XML
file Flutter manages).

```xml
<key>NSCameraUsageDescription</key>
<string>Secure Chat needs camera access for video calls.</string>

<key>NSMicrophoneUsageDescription</key>
<string>Secure Chat needs microphone access for voice and video calls.</string>

<key>NSFaceIDUsageDescription</key>
<string>Secure Chat can use Face ID to protect access to your messages.</string>
```

## Screenshot/recording note for iOS

Unlike Android's `FLAG_SECURE`, iOS has no API to block screenshots.
`SecurityService` in this scaffold uses `screen_protector` to:

- Detect screenshots after they happen (`UIApplication.userDidTakeScreenshotNotification`)
  and notify the user/peer.
- Detect live screen recording/AirPlay mirroring
  (`UIScreen.capturedDidChangeNotification`) and can blur sensitive
  content while it's active.

Be upfront about this distinction in your app's UI/marketing — "detects
and alerts" on iOS, "blocks outright" on Android.
