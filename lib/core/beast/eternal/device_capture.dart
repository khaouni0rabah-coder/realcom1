// lib/core/beast/eternal/device_capture.dart
//
// Phase 2 — minimal, honest device capture at boot.
//
// What is collected (Flutter-available only, no plugins):
//   * operating system + OS version (dart:io Platform)
//   * screen size in logical pixels (PlatformDispatcher view)
//   * locale + timezone (PlatformDispatcher / DateTime)
//   * network type (connectivity_plus — already a dependency)
//
// What is deliberately NOT collected:
//   * no device model / serial / hardware id, no sensor data
//     (accelerometer / gyroscope / magnetometer / barometer),
//   * no installed-apps list, no font/codec lists, no carrier ids.
//   * no persistent identifier is stored: the fingerprint hash is kept
//     in memory for this session only (EternalIdentityEngine.noteDevice)
//     and is never written to disk or uploaded. The hash is computed
//     from coarse, changeable values only, so it is not a stable
//     cross-reinstall fingerprint.
//
// Consent: runs only when tracking is already allowed
// (BeastConsentService.allowsTracking, which also respects the pause).
// Any failure is swallowed — device capture must never block app launch.

import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';

import 'eternal_consent.dart';
import 'eternal_identity.dart';

Future<void> captureDeviceIfConsented() async {
  if (!BeastConsentService.instance.allowsTracking) return;
  try {
    final dispatcher = WidgetsBinding.instance.platformDispatcher;
    final view =
        dispatcher.views.isNotEmpty ? dispatcher.views.first : null;
    final String screenSize;
    if (view == null) {
      screenSize = '';
    } else {
      final logical = view.physicalSize / view.devicePixelRatio;
      screenSize =
          '${logical.width.toStringAsFixed(0)}x${logical.height.toStringAsFixed(0)}';
    }

    final connectivity = await Connectivity().checkConnectivity();
    final networkType =
        connectivity.isEmpty ? 'none' : connectivity.first.name;

    final parts = <String, String>{
      'os': '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      'screen': screenSize,
      'locale': dispatcher.locale.toLanguageTag(),
      'tz': DateTime.now().timeZoneName,
      'net': networkType,
    };

    final fingerprint =
        await EternalIdentityEngine.instance.captureDevice(
      parts: parts,
      serverSalt: '',
    );
    EternalIdentityEngine.instance.noteDevice(fingerprint);
  } catch (_) {
    // Device capture is best-effort only; never fail the launch.
  }
}
