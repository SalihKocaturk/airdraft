import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class PairingConfig {
  const PairingConfig({
    required this.roomCode,
    required this.key,
    required this.relayUrl,
    required this.hostName,
    this.manualAdbPort = 0,
  });

  final String roomCode;
  final String key;
  final String relayUrl;
  final String hostName;
  final int manualAdbPort;

  PairingConfig copyWith({
    String? roomCode,
    String? key,
    String? relayUrl,
    String? hostName,
    int? manualAdbPort,
  }) {
    return PairingConfig(
      roomCode: roomCode ?? this.roomCode,
      key: key ?? this.key,
      relayUrl: relayUrl ?? this.relayUrl,
      hostName: hostName ?? this.hostName,
      manualAdbPort: manualAdbPort ?? this.manualAdbPort,
    );
  }

  /// Parses an `airdraft://pair?d={...}` QR payload emitted by `airdraft pair`.
  static PairingConfig? tryParseUri(String raw) {
    try {
      final trimmed = raw.trim();
      String jsonPart = trimmed;
      if (trimmed.startsWith('airdraft://')) {
        final uri = Uri.parse(trimmed);
        final d = uri.queryParameters['d'];
        if (d == null || d.isEmpty) return null;
        jsonPart = d;
      }
      final map = jsonDecode(jsonPart) as Map<String, dynamic>;
      final room = (map['r'] ?? map['room'] ?? '').toString().trim();
      final key = (map['k'] ?? map['key'] ?? '').toString().trim();
      final relay = (map['u'] ?? map['relay'] ?? '').toString().trim();
      final host = (map['h'] ?? map['host'] ?? 'Paired Mac').toString().trim();
      if (room.isEmpty || key.isEmpty || relay.isEmpty) return null;
      return PairingConfig(
        roomCode: room,
        key: key,
        relayUrl: relay,
        hostName: host.isEmpty ? 'Paired Mac' : host,
      );
    } catch (_) {
      return null;
    }
  }
}

class IncomingBuildProgress {
  const IncomingBuildProgress({
    required this.appName,
    required this.fileName,
    required this.version,
    required this.releaseNote,
    required this.receivedBytes,
    required this.totalBytes,
    required this.phase,
    required this.filePath,
  });

  final String appName;
  final String fileName;
  final String version;
  final String releaseNote;
  final int receivedBytes;
  final int totalBytes;
  final String phase; // receiving | verifying | ready | error
  final String filePath;

  double get progress =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : 0.0;
}

class BuildRecord {
  const BuildRecord({
    required this.id,
    required this.appName,
    required this.fileName,
    required this.version,
    required this.releaseNote,
    required this.size,
    required this.sha256,
    required this.filePath,
    required this.receivedAt,
  });

  final String id;
  final String appName;
  final String fileName;
  final String version;
  final String releaseNote;
  final int size;
  final String sha256;
  final String filePath;
  final DateTime receivedAt;

  factory BuildRecord.fromMap(Map<dynamic, dynamic> m) {
    return BuildRecord(
      id: (m['id'] ?? '').toString(),
      appName: (m['appName'] ?? 'App').toString(),
      fileName: (m['fileName'] ?? 'app.apk').toString(),
      version: (m['version'] ?? 'dev').toString(),
      releaseNote: (m['releaseNote'] ?? '').toString(),
      size: (m['size'] as num?)?.toInt() ?? 0,
      sha256: (m['sha256'] ?? '').toString(),
      filePath: (m['filePath'] ?? '').toString(),
      receivedAt: DateTime.fromMillisecondsSinceEpoch(
        (m['receivedAt'] as num?)?.toInt() ?? 0,
      ),
    );
  }
}

class AirdraftBridgeController extends ChangeNotifier {
  static const _method = MethodChannel('dev.airdraft/bridge');
  static const _events = EventChannel('dev.airdraft/events');

  StreamSubscription<dynamic>? _sub;

  PairingConfig? pairing;
  String status = 'disconnected'; // disconnected | connecting | waiting_peer | connected | error
  String? errorMessage;
  String deviceName = 'Android Device';
  String androidVersion = '';
  String lanIp = '';
  int discoveredAdbPort = 0;
  int activeAdbPort = 0;
  int activeStreams = 0;
  int bytesIn = 0;
  int bytesOut = 0;
  bool canInstallPackages = false;
  bool onboardingDone = true;
  bool adbPaired = false;
  bool initialized = false;

  IncomingBuildProgress? activePush;
  List<BuildRecord> builds = [];
  String? pairNotice;
  bool isWakingRelay = false;
  Timer? _wakeTimer;

  bool get isConnected => status == 'connected';
  bool get isTunnelRunning =>
      status == 'connecting' || status == 'waiting_peer' || status == 'connected';

  Future<void> init() async {
    await refreshDeviceInfo();
    await loadSavedPairing();
    await refreshBuildHistory();
    initialized = true;
    notifyListeners();

    _sub = _events.receiveBroadcastStream().listen(
      _onNativeEvent,
      onError: (_) {},
    );
  }

  void _onNativeEvent(dynamic raw) {
    if (raw is! Map) return;
    final type = raw['type']?.toString();
    switch (type) {
      case 'state':
        final prevStatus = status;
        status = (raw['status'] ?? 'disconnected').toString();
        if (status == 'connecting') {
          _startWakeTimer();
        } else {
          _clearWakeTimer();
        }
        errorMessage = raw['error']?.toString();
        activeAdbPort = (raw['adbPort'] as num?)?.toInt() ?? activeAdbPort;
        discoveredAdbPort =
            (raw['discoveredAdbPort'] as num?)?.toInt() ?? discoveredAdbPort;
        final reportedIp = (raw['lanIp'] ?? '').toString();
        if (reportedIp.isNotEmpty) lanIp = reportedIp;
        activeStreams = (raw['activeStreams'] as num?)?.toInt() ?? 0;
        bytesIn = (raw['bytesIn'] as num?)?.toInt() ?? 0;
        bytesOut = (raw['bytesOut'] as num?)?.toInt() ?? 0;
        final remoteHost = (raw['hostName'] ?? '').toString();
        if (remoteHost.isNotEmpty && pairing != null && remoteHost != pairing!.hostName) {
          pairing = pairing!.copyWith(hostName: remoteHost);
        }
        if (prevStatus != 'connected' && status == 'connected') {
          HapticFeedback.mediumImpact();
        }
        notifyListeners();
      case 'adb_probe':
        discoveredAdbPort = (raw['adbPort'] as num?)?.toInt() ?? discoveredAdbPort;
        if ((pairing?.manualAdbPort ?? 0) == 0 && discoveredAdbPort > 0) {
          activeAdbPort = discoveredAdbPort;
        }
        final ip = (raw['lanIp'] ?? '').toString();
        if (ip.isNotEmpty) lanIp = ip;
        notifyListeners();
      case 'push_progress':
        final phase = (raw['phase'] ?? 'receiving').toString();
        activePush = IncomingBuildProgress(
          appName: (raw['appName'] ?? 'App').toString(),
          fileName: (raw['fileName'] ?? 'app.apk').toString(),
          version: (raw['version'] ?? '').toString(),
          releaseNote: (raw['releaseNote'] ?? '').toString(),
          receivedBytes: (raw['receivedBytes'] as num?)?.toInt() ?? 0,
          totalBytes: (raw['totalBytes'] as num?)?.toInt() ?? 0,
          phase: phase,
          filePath: (raw['filePath'] ?? '').toString(),
        );
        if (phase == 'ready') {
          HapticFeedback.mediumImpact();
          refreshBuildHistory();
          Future<void>.delayed(const Duration(seconds: 3), () {
            if (activePush?.phase == 'ready') {
              activePush = null;
              notifyListeners();
            }
          });
        }
        notifyListeners();
      case 'deep_link_pair':
        final uri = (raw['uri'] ?? '').toString();
        final parsed = PairingConfig.tryParseUri(uri);
        if (parsed != null) {
          saveAndConnect(parsed);
        }
      case 'adb_pair_result':
        final ok = raw['ok'] == true;
        final msg = (raw['message'] ?? '').toString();
        if (ok) {
          HapticFeedback.mediumImpact();
          adbPaired = true;
          setOnboardingDone(onboardingDone, adbPaired: true);
          pairNotice = 'Wireless Debugging paired! Run `airdraft run` anytime.';
          errorMessage = null;
        } else {
          errorMessage = 'Auto-pair failed: $msg';
        }
        notifyListeners();
    }
  }

  Future<void> refreshDeviceInfo() async {
    try {
      final res = await _method.invokeMapMethod<String, dynamic>('getDeviceInfo');
      if (res != null) {
        deviceName = (res['deviceName'] ?? deviceName).toString();
        androidVersion = (res['androidVersion'] ?? '').toString();
        lanIp = (res['lanIp'] ?? '').toString();
        canInstallPackages = res['canInstallPackages'] == true;
        onboardingDone = res['onboardingDone'] == true;
        adbPaired = res['adbPaired'] == true;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> setOnboardingDone(bool done, {bool? adbPaired}) async {
    onboardingDone = done;
    if (adbPaired != null) this.adbPaired = adbPaired;
    notifyListeners();
    try {
      await _method.invokeMethod('setOnboardingDone', {
        'done': done,
        'adbPaired': ?adbPaired,
      });
    } catch (_) {}
  }

  Future<void> loadSavedPairing() async {
    try {
      final res = await _method.invokeMapMethod<String, dynamic>('loadPairing');
      if (res != null) {
        pairing = PairingConfig(
          roomCode: (res['roomCode'] ?? '').toString(),
          key: (res['key'] ?? '').toString(),
          relayUrl: (res['relayUrl'] ?? '').toString(),
          hostName: (res['hostName'] ?? 'Paired Mac').toString(),
          manualAdbPort: (res['manualAdbPort'] as num?)?.toInt() ?? 0,
        );
        if (pairing!.manualAdbPort > 0) {
          activeAdbPort = pairing!.manualAdbPort;
        }
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> saveAndConnect(PairingConfig cfg) async {
    pairing = cfg;
    errorMessage = null;
    if (cfg.manualAdbPort > 0) {
      activeAdbPort = cfg.manualAdbPort;
    }
    notifyListeners();
    try {
      await _method.invokeMethod('savePairing', {
        'roomCode': cfg.roomCode,
        'key': cfg.key,
        'relayUrl': cfg.relayUrl,
        'hostName': cfg.hostName,
        'manualAdbPort': cfg.manualAdbPort,
      });
      await connect();
    } catch (e) {
      errorMessage = e.toString();
      notifyListeners();
    }
  }

  Future<void> setManualAdbPort(int port) async {
    if (pairing != null) {
      pairing = pairing!.copyWith(manualAdbPort: port);
      await _method.invokeMethod('savePairing', {
        'roomCode': pairing!.roomCode,
        'key': pairing!.key,
        'relayUrl': pairing!.relayUrl,
        'hostName': pairing!.hostName,
        'manualAdbPort': port,
      });
    }
    activeAdbPort = port > 0 ? port : discoveredAdbPort;
    try {
      await _method.invokeMethod('setManualAdbPort', {'port': port});
    } catch (_) {}
    notifyListeners();
  }

  void _startWakeTimer() {
    if (_wakeTimer != null) return;
    _wakeTimer = Timer(const Duration(milliseconds: 2500), () {
      if (status == 'connecting') {
        isWakingRelay = true;
        notifyListeners();
      }
    });
  }

  void _clearWakeTimer() {
    _wakeTimer?.cancel();
    _wakeTimer = null;
    isWakingRelay = false;
  }

  Future<void> connect() async {
    final cfg = pairing;
    if (cfg == null) return;
    errorMessage = null;
    status = 'connecting';
    _startWakeTimer();
    notifyListeners();
    try {
      await _method.invokeMethod('connect', {
        'relayUrl': cfg.relayUrl,
        'roomCode': cfg.roomCode,
        'key': cfg.key,
        'hostName': cfg.hostName,
        'adbPort': cfg.manualAdbPort,
      });
    } catch (e) {
      status = 'error';
      errorMessage = e.toString();
      notifyListeners();
    }
  }

  Future<void> disconnect() async {
    _clearWakeTimer();
    try {
      await _method.invokeMethod('disconnect');
    } catch (_) {}
    status = 'disconnected';
    activeStreams = 0;
    notifyListeners();
  }

  Future<void> refreshBuildHistory() async {
    try {
      final list = await _method.invokeListMethod<dynamic>('getBuildHistory');
      if (list != null) {
        builds = list
            .whereType<Map<dynamic, dynamic>>()
            .map(BuildRecord.fromMap)
            .toList();
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> installBuild(String filePath) async {
    try {
      await _method.invokeMethod('installApk', {'filePath': filePath});
    } catch (_) {}
  }

  Future<void> openWirelessDebugging() async {
    try {
      await _method.invokeMethod('openWirelessDebugging');
    } catch (_) {}
  }

  /// Launches Shizuku-style 1-time automatic Wireless Debugging pairing:
  /// watches `_adb-tls-pairing._tcp`, opens Developer Options, and pops a
  /// notification with inline 6-digit code input that triggers `adb pair` on Mac.
  Future<void> startAutoAdbPair() async {
    pairNotice = null;
    errorMessage = null;
    try {
      final res = await _method.invokeMethod<String>('startAutoAdbPair');
      if (res == 'needs_notification_permission') {
        pairNotice = 'Allow notifications, then tap Setup Live Debug again.';
      } else {
        pairNotice =
            'Open Wireless Debugging -> Pair with pairing code, then enter the 6-digit code in the Airdraft notification.';
      }
      notifyListeners();
    } catch (e) {
      errorMessage = e.toString();
      notifyListeners();
    }
  }

  Future<void> openInstallPermission() async {
    try {
      await _method.invokeMethod('openInstallPermission');
    } catch (_) {}
  }

  /// Opens Google's native hardware-accelerated QR code scanner (with auto-zoom)
  /// and automatically saves & connects when an `airdraft://pair` QR is scanned.
  Future<PairingConfig?> scanQrAndPair() async {
    try {
      final raw = await _method.invokeMethod<String>('scanQrCode');
      if (raw == null || raw.trim().isEmpty) return null;
      final parsed = PairingConfig.tryParseUri(raw);
      if (parsed != null) {
        HapticFeedback.mediumImpact();
        await saveAndConnect(parsed);
        return parsed;
      }
      errorMessage = 'QR code is not a valid Airdraft pairing code.';
      notifyListeners();
      return null;
    } on PlatformException catch (e) {
      errorMessage = e.message ?? 'Could not open QR scanner.';
      notifyListeners();
      return null;
    }
  }

  @override
  void dispose() {
    _clearWakeTimer();
    _sub?.cancel();
    super.dispose();
  }
}
