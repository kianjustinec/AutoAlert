# AutoAlert (VigilEyeZzZzZz)

Driver fatigue detection and alert system prototype with:

- Sign up/sign in with Firebase Auth
- Firestore-backed profiles (driver/relative linking)
- Drive Mode with fatigue event logging and critical alert escalation
- Device vibration alerts and optional GPS tagging
- Offline queue for events (flush when back online)
- Fatigue Log page (events and critical alerts)

## Development

- Flutter: stable channel
- Firebase: `firebase_core`, `firebase_auth`, `cloud_firestore`
- Android build: use stable Build Tools (35+), avoid preview versions

## Run
1) Ensure `google-services.json` (Android) and iOS configs are in place for your Firebase project.
2) Get dependencies and run:

```powershell
flutter pub get
flutter run
```

## Tests
Run the basic widget test:

```powershell
flutter test
```

## Drive Mode (simulated)

The current build includes a simulator for drowsiness events while you wire up your real sensors/camera:

- Start/Stop from Home → "Start Drive Mode" button
- On simulated detection:
	- Vibrates the device (seat vibration proxy)
	- Logs an entry to Firestore under `users/{uid}/fatigueEvents`
	- If 3 events occur within 10 minutes → writes to `users/{uid}/criticalAlerts` and publishes a copy to a global `criticalAlertsFeed` (for admin/relative dashboards)
- Shows a live list of recent events and a full history in Fatigue Log
- Adds GPS coordinates when permission is granted

Replace the simulator with your actual detection pipeline (camera/ML or external sensors) by calling:

- `DriveModeService.instance.start()` when driving starts
- `DriveModeService.instance.stop()` when driving stops
- and triggering `DriveModeService.instance` internals similarly to `_onFatigueDetected()` for real events

## Permissions

- Android: INTERNET, VIBRATE, ACCESS_COARSE_LOCATION, ACCESS_FINE_LOCATION are declared in `android/app/src/main/AndroidManifest.xml`.
- iOS: `NSLocationWhenInUseUsageDescription` added in `ios/Runner/Info.plist`.

If you need background GPS while the app is not in the foreground, additional setup is required (e.g., `ACCESS_BACKGROUND_LOCATION` on Android and background modes on iOS).

## Firestore Data

- `users/{uid}`: profile document
- `users/{uid}/fatigueEvents`: per-event list with `timestamp`, `type`, optional `lat`/`lng`
- `users/{uid}/criticalAlerts`: escalations after threshold
- `criticalAlertsFeed`: global feed for admin/relative dashboards

Suggested security rules (adjust to your model):

```
rules_version = '2';
service cloud.firestore {
	match /databases/{database}/documents {
		match /users/{uid} {
			allow read, write: if request.auth != null && request.auth.uid == uid;

			match /fatigueEvents/{doc} {
				allow read, write: if request.auth != null && request.auth.uid == uid;
			}
			match /criticalAlerts/{doc} {
				allow read, write: if request.auth != null && request.auth.uid == uid;
			}
		}
		match /criticalAlertsFeed/{doc} {
			// readable by admin app; restrict as needed
			allow read: if true; 
			allow create: if request.auth != null; 
			allow update, delete: if false; 
		}
	}
}
```

## Wear OS / Smartwatch

This app can notify a paired Wear OS smartwatch using Android notifications. For tighter integration (bidirectional control, haptics), add a small Wear OS companion app and communicate via the Data Layer API or BLE. Next steps can include:

- Trigger watch vibration and notification on each fatigue event and on critical alerts
- Show event count and driver status on watch
- Optional: watch as a secondary sensor (head nod detection via IMU)

## Offline Operation

Events are buffered locally (SharedPreferences) when the device is offline and flushed periodically when connectivity returns.

