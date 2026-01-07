import 'package:flutter/material.dart';
import '../backend/auth_services.dart';
import '../backend/drive_mode.dart';
import '../backend/feature_flags.dart';
import '../backend/theme_controller.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:permission_handler/permission_handler.dart';

class DriverHomePage extends StatefulWidget {
  const DriverHomePage({super.key});

  @override
  State<DriverHomePage> createState() => _DriverHomePageState();
}

class _DriverHomePageState extends State<DriverHomePage> {
  bool _driveModeActive = false;

  @override
  void initState() {
    super.initState();
    // If forced via flag, auto-start Drive Mode for simulation/demos
    if (kForceDriveModeOnStart) {
      _driveModeActive = true;
      // Delay to ensure widgets/bindings initialized
      WidgetsBinding.instance.addPostFrameCallback((_) {
        DriveModeService.instance.start();
        setState(() {});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: ThemeController.instance.driverMode,
      builder: (context, mode, _) {
        final themedata = ThemeController.instance.themeForMode(mode);
        return Theme(
          data: themedata,
          child: Builder(
            builder: (ctx) {
              final bg = Theme.of(ctx).scaffoldBackgroundColor;

              return Scaffold(
                drawer: Drawer(
                  child: ListView(
                    padding: EdgeInsets.zero,
                    children: [
                      const DrawerHeader(
                        decoration: BoxDecoration(color: Colors.indigo),
                        child: Text(
                          'Menu',
                          style: TextStyle(color: Colors.white, fontSize: 20),
                        ),
                      ),
                      ListTile(
                        leading: const Icon(Icons.settings),
                        title: const Text('Settings'),
                        onTap: () {
                          final nav = Navigator.of(ctx);
                          nav.pop();
                          nav.pushNamed('/settings');
                        },
                      ),
                      ListTile(
                        leading: const Icon(Icons.person_outline),
                        title: const Text('Profile'),
                        onTap: () {
                          final nav = Navigator.of(ctx);
                          nav.pop();
                          nav.pushNamed('/profile');
                        },
                      ),
                      ListTile(
                        leading: const Icon(Icons.info_outline),
                        title: const Text('About'),
                        onTap: () {
                          final nav = Navigator.of(ctx);
                          nav.pop();
                          nav.pushNamed('/about');
                        },
                      ),
                      ListTile(
                        leading: const Icon(Icons.list_alt),
                        title: const Text('Fatigue Log'),
                        onTap: () {
                          final nav = Navigator.of(ctx);
                          nav.pop();
                          nav.pushNamed('/fatigue-log');
                        },
                      ),
                      const Divider(),
                      ListTile(
                        leading: const Icon(Icons.logout, color: Colors.red),
                        title: const Text('Sign Out'),
                        onTap: () async {
                          final nav = Navigator.of(ctx);
                          nav.pop();
                          try {
                            await authServices.value.signOut();
                          } catch (_) {}
                          nav.pushNamedAndRemoveUntil('/', (r) => false);
                        },
                      ),
                    ],
                  ),
                ),
                appBar: AppBar(
                  backgroundColor: bg,
                  elevation: 0,
                  centerTitle: true,
                  title: const Text(
                    'AutoAlert',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.5,
                    ),
                  ),
                  bottom: PreferredSize(
                    preferredSize: const Size.fromHeight(1),
                    child: Container(
                      height: 1,
                      color: Theme.of(
                        ctx,
                      ).colorScheme.onSurfaceVariant.withValues(alpha: 0.15),
                    ),
                  ),
                ),
                body: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            icon: Icon(
                              _driveModeActive
                                  ? Icons.car_crash
                                  : Icons.directions_car,
                            ),
                            onPressed: () => _handleDriveModeTap(ctx),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _driveModeActive
                                  ? Colors.green
                                  : const Color(0xFFBDBDBD),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 28),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(28),
                              ),
                              elevation: 0,
                            ),
                            label: Text(
                              _driveModeActive ? 'Drive Mode ON' : 'Drive Mode',
                              style: const TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.3,
                              ),
                            ),
                          ),
                        ),
                        if (_driveModeActive) ...[
                          const SizedBox(height: 24),
                          Card(
                            color: Theme.of(ctx)
                                .colorScheme
                                .surfaceContainerHigh
                                .withValues(alpha: 0.35),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Recent fatigue events',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  const _RecentEventsList(),
                                  const SizedBox(height: 8),
                                  Text(
                                    'Note: This is a simulator. Connect real sensors/camera to replace this logic.',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Theme.of(ctx).colorScheme.onSurface
                                          .withValues(alpha: 0.7),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

    Future<void> _handleDriveModeTap(BuildContext context) async {
      // Toggle drive mode and ensure the drowsiness monitor opens for camera permissions.
      if (_driveModeActive) {
        setState(() => _driveModeActive = false);
        DriveModeService.instance.stop();
        return;
      }

      final status = await Permission.camera.request();
      if (!context.mounted) return;
      if (status.isPermanentlyDenied) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Camera permission permanently denied. Please enable it in Settings to use Drive Mode.',
            ),
          ),
        );
        await openAppSettings();
        return;
      }
      if (!status.isGranted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Camera permission is required for Drive Mode.')),
        );
        return;
      }

      setState(() => _driveModeActive = true);
      DriveModeService.instance.start();

      final nav = Navigator.of(context);
      await nav.pushNamed('/drowsiness-monitor');

      if (!context.mounted) return;
      setState(() => _driveModeActive = false);
      DriveModeService.instance.stop();
    }
}

class _RecentEventsList extends StatelessWidget {
  const _RecentEventsList();

  @override
  Widget build(BuildContext context) {
    final uid = authServices.value.currentUser?.uid;
    if (uid == null) return const SizedBox.shrink();
    final stream = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('fatigueEvents')
        .orderBy('timestamp', descending: true)
        .limit(5)
        .snapshots();
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: stream,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const LinearProgressIndicator();
        }
        final docs = snap.data?.docs ?? const [];
        if (docs.isEmpty) return const Text('No events yet.');
        return Column(
          children: [
            for (final d in docs)
              ListTile(
                dense: true,
                leading: const Icon(Icons.warning_amber, color: Colors.amber),
                title: Text('${d.data()['type']}'),
                subtitle: Text(
                  '${(d.data()['timestamp'] as Timestamp).toDate()}',
                ),
                trailing: (d.data()['lat'] != null && d.data()['lng'] != null)
                    ? const Icon(
                        Icons.location_pin,
                        color: Colors.lightBlueAccent,
                      )
                    : null,
              ),
          ],
        );
      },
    );
  }
}
