import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../services/airdraft_bridge.dart';
import '../theme/airdraft_theme.dart';
import '../widgets/fluid_pressable.dart';
import '../widgets/pair_sheet.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.controller});

  final AirdraftBridgeController controller;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  int _tabIndex = 0;

  AirdraftBridgeController get _ctrl => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _ctrl.refreshDeviceInfo();
      _ctrl.refreshBuildHistory();
    }
  }

  Future<void> _openPairSheet() async {
    final result = await showAirdraftPairSheet(context, existing: _ctrl.pairing);
    if (result != null) {
      await _ctrl.saveAndConnect(result);
    }
  }

  Future<void> _openManualPortDialog() async {
    final c = context.colors;
    final current = _ctrl.pairing?.manualAdbPort ?? 0;
    final textCtrl = TextEditingController(
      text: current > 0 ? '$current' : '',
    );

    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text(
          'Wireless ADB Port',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Airdraft discovers your Wireless Debugging port automatically via mDNS. Leave empty for Auto, or set a custom port (e.g. 5555).',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 14),
            TextField(
              controller: textCtrl,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              style: TextStyle(
                fontSize: 16,
                color: c.inkPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              decoration: InputDecoration(
                hintText: 'Auto-discover (mDNS)',
                filled: true,
                fillColor: c.canvas,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: c.hairline),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(0),
            child: const Text('Use Auto'),
          ),
          TextButton(
            onPressed: () {
              final parsed = int.tryParse(textCtrl.text.trim()) ?? 0;
              Navigator.of(ctx).pop(parsed);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (picked != null) {
      await _ctrl.setManualAdbPort(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        return Scaffold(
          backgroundColor: c.canvas,
          body: Stack(
            children: [
              // Main scrollable content passing beneath translucent top & bottom chrome
              Positioned.fill(
                child: AnimatedSwitcher(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : AirdraftMotion.uiStandard,
                  switchInCurve: AirdraftMotion.easeOut,
                  switchOutCurve: AirdraftMotion.easeOut,
                  transitionBuilder: (child, anim) {
                    return FadeTransition(
                      opacity: anim,
                      child: ScaleTransition(
                        scale: Tween<double>(begin: 0.985, end: 1.0).animate(anim),
                        child: child,
                      ),
                    );
                  },
                  child: _tabIndex == 0
                      ? _TunnelView(
                          key: const ValueKey('tunnel'),
                          controller: _ctrl,
                          topPadding: topInset + 76,
                          bottomPadding: bottomInset + 104,
                          onPairTap: _openPairSheet,
                          onManualPortTap: _openManualPortDialog,
                        )
                      : _BuildsView(
                          key: const ValueKey('builds'),
                          controller: _ctrl,
                          topPadding: topInset + 76,
                          bottomPadding: bottomInset + 104,
                        ),
                ),
              ),

              // Floating translucent top header
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: _TopChromeBar(
                  topInset: topInset,
                  isConnected: _ctrl.isConnected,
                  onPairTap: _openPairSheet,
                ),
              ),

              // Floating translucent bottom segmented navigation pill
              Positioned(
                left: 0,
                right: 0,
                bottom: bottomInset + 18,
                child: Center(
                  child: FluidSegmentedPill(
                    selectedIndex: _tabIndex,
                    onChanged: (idx) => setState(() => _tabIndex = idx),
                    buildBadgeCount: _ctrl.builds.length,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TopChromeBar extends StatelessWidget {
  const _TopChromeBar({
    required this.topInset,
    required this.isConnected,
    required this.onPairTap,
  });

  final double topInset;
  final bool isConnected;
  final VoidCallback onPairTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: EdgeInsets.fromLTRB(20, topInset + 12, 20, 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            c.canvas,
            c.canvas.withValues(alpha: 0.92),
            c.canvas.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.72, 1.0],
        ),
      ),
      child: Row(
        children: [
          Text(
            'Airdraft',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(width: 8),
          AnimatedContainer(
            duration: AirdraftMotion.uiStandard,
            curve: AirdraftMotion.easeOut,
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isConnected
                  ? c.connected
                  : c.inkTertiary.withValues(alpha: 0.35),
            ),
          ),
          const Spacer(),
          FluidPressable(
            onTap: onPairTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: c.hairline),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.qr_code_rounded, size: 16, color: c.inkPrimary),
                  const SizedBox(width: 6),
                  Text(
                    'Pair',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: c.inkPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TunnelView extends StatelessWidget {
  const _TunnelView({
    super.key,
    required this.controller,
    required this.topPadding,
    required this.bottomPadding,
    required this.onPairTap,
    required this.onManualPortTap,
  });

  final AirdraftBridgeController controller;
  final double topPadding;
  final double bottomPadding;
  final VoidCallback onPairTap;
  final VoidCallback onManualPortTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final pairing = controller.pairing;

    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.fromLTRB(20, topPadding, 20, bottomPadding),
      children: [
        // Hero Live Connection Surface
        _SurfaceCard(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _StatusBadge(status: controller.status),
                  const Spacer(),
                  if (pairing != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: c.canvas,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: c.hairline),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.lock_outline_rounded,
                            size: 12,
                            color: c.inkSecondary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'E2EE',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: c.inkSecondary,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              Text(
                pairing?.hostName ?? 'No Computer Paired',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              Text(
                pairing != null
                    ? 'Room ${pairing.roomCode} • ${_formatRelayHost(pairing.relayUrl)}'
                    : 'Pair with `airdraft pair` on your Mac to stream `flutter run` and APK builds over Wi-Fi or 4G/5G.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              if (controller.errorMessage != null) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: c.danger.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: c.danger.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Text(
                    controller.errorMessage!,
                    style: TextStyle(
                      fontSize: 13,
                      color: c.danger,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 20),

              // Tabular Telemetry Grid
              Row(
                children: [
                  Expanded(
                    child: _TelemetryTile(
                      label: 'ADB Port',
                      value: controller.activeAdbPort > 0
                          ? ':${controller.activeAdbPort}'
                          : 'Waiting',
                      onTap: onManualPortTap,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _TelemetryTile(
                      label: 'Streams',
                      value: '${controller.activeStreams}',
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _TelemetryTile(
                      label: 'Traffic',
                      value: _formatBytes(
                        controller.bytesIn + controller.bytesOut,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              // Primary Action Button
              FluidPressable(
                onTap: pairing == null
                    ? onPairTap
                    : (controller.isTunnelRunning
                        ? controller.disconnect
                        : controller.connect),
                child: AnimatedContainer(
                  duration: AirdraftMotion.uiStandard,
                  curve: AirdraftMotion.easeOut,
                  width: double.infinity,
                  height: 52,
                  decoration: BoxDecoration(
                    color: controller.isTunnelRunning
                        ? c.danger.withValues(alpha: 0.12)
                        : c.inkPrimary,
                    borderRadius: BorderRadius.circular(16),
                    border: controller.isTunnelRunning
                        ? Border.all(color: c.danger.withValues(alpha: 0.25))
                        : null,
                  ),
                  child: Center(
                    child: Text(
                      pairing == null
                          ? 'Pair with Computer'
                          : (controller.isTunnelRunning
                              ? 'Disconnect Tunnel'
                              : 'Start Live Tunnel'),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                        color: controller.isTunnelRunning
                            ? c.danger
                            : c.surface,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        // Live incoming push banner if an APK is streaming right now
        if (controller.activePush != null) ...[
          const SizedBox(height: 14),
          _IncomingBuildCard(push: controller.activePush!),
        ],

        const SizedBox(height: 16),

        // Device Readiness Checklist
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            'Device Readiness',
            style: Theme.of(context).textTheme.labelMedium,
          ),
        ),
        _SurfaceCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              _ChecklistRow(
                icon: Icons.developer_mode_rounded,
                title: 'Wireless Debugging',
                subtitle: controller.activeAdbPort > 0
                    ? 'Detected on port ${controller.activeAdbPort} (tap to override)'
                    : 'Enable Wireless Debugging for live `flutter run`',
                ready: controller.activeAdbPort > 0,
                onTap: controller.activeAdbPort > 0
                    ? onManualPortTap
                    : controller.openWirelessDebugging,
              ),
              Divider(height: 1, indent: 56, color: c.hairline),
              _ChecklistRow(
                icon: Icons.system_update_alt_rounded,
                title: 'Instant APK Install',
                subtitle: controller.canInstallPackages
                    ? 'Ready for 1-tap `airdraft push` installs'
                    : 'Allow Airdraft to install pushed test builds',
                ready: controller.canInstallPackages,
                onTap: controller.openInstallPermission,
              ),
              Divider(height: 1, indent: 56, color: c.hairline),
              _ChecklistRow(
                icon: Icons.smartphone_rounded,
                title: controller.deviceName,
                subtitle: controller.lanIp.isNotEmpty
                    ? 'Android ${controller.androidVersion} • LAN ${controller.lanIp}'
                    : 'Android ${controller.androidVersion} • Cellular / Offline',
                ready: true,
                onTap: controller.refreshDeviceInfo,
              ),
            ],
          ),
        ),
      ],
    );
  }

  static String _formatRelayHost(String url) {
    try {
      return Uri.parse(url).host;
    } catch (_) {
      return url;
    }
  }
}

class _BuildsView extends StatelessWidget {
  const _BuildsView({
    super.key,
    required this.controller,
    required this.topPadding,
    required this.bottomPadding,
  });

  final AirdraftBridgeController controller;
  final double topPadding;
  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;

    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.fromLTRB(20, topPadding, 20, bottomPadding),
      children: [
        if (controller.activePush != null) ...[
          _IncomingBuildCard(push: controller.activePush!),
          const SizedBox(height: 16),
        ],
        if (controller.builds.isEmpty)
          _SurfaceCard(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: c.canvas,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: c.hairline),
                  ),
                  child: Icon(
                    Icons.layers_outlined,
                    size: 20,
                    color: c.inkPrimary,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'No Builds Received Yet',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                Text(
                  'Push any debug or release APK straight to this phone without cables or console uploads. Previous builds stay cached here for 1-tap rollback.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: c.canvas,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: c.hairline),
                  ),
                  child: Text(
                    '\$ airdraft push --build',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: c.inkPrimary,
                    ),
                  ),
                ),
              ],
            ),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              'Received Builds (${controller.builds.length})',
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
          for (final build in controller.builds) ...[
            _BuildHistoryTile(
              buildRecord: build,
              onInstall: () => controller.installBuild(build.filePath),
            ),
            const SizedBox(height: 10),
          ],
        ],
      ],
    );
  }
}

class _IncomingBuildCard extends StatelessWidget {
  const _IncomingBuildCard({required this.push});

  final IncomingBuildProgress push;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final pct = (push.progress * 100).round();

    return _SurfaceCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                push.phase == 'ready'
                    ? Icons.check_circle_rounded
                    : Icons.downloading_rounded,
                size: 18,
                color: push.phase == 'ready' ? c.connected : c.accent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  push.appName,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Text(
                push.phase == 'verifying'
                    ? 'Verifying SHA-256'
                    : (push.phase == 'ready' ? 'Verified' : '$pct%'),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: push.phase == 'ready' ? c.connected : c.accent,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: push.phase == 'verifying' ? null : push.progress,
              minHeight: 5,
              backgroundColor: c.canvas,
              color: push.phase == 'ready' ? c.connected : c.accent,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '${push.fileName} • ${_formatBytes(push.receivedBytes)} / ${_formatBytes(push.totalBytes)}',
            style: TextStyle(
              fontSize: 12,
              color: c.inkSecondary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _BuildHistoryTile extends StatelessWidget {
  const _BuildHistoryTile({
    required this.buildRecord,
    required this.onInstall,
  });

  final BuildRecord buildRecord;
  final VoidCallback onInstall;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return _SurfaceCard(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        buildRecord.appName,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: c.canvas,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: c.hairline),
                      ),
                      child: Text(
                        buildRecord.version,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: c.inkSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  buildRecord.releaseNote.isNotEmpty
                      ? buildRecord.releaseNote
                      : buildRecord.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 6),
                Text(
                  '${_formatBytes(buildRecord.size)} • sha ${buildRecord.sha256}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: c.inkTertiary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          FluidPressable(
            onTap: onInstall,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                color: c.accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                'Install',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: c.accent,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final (Color dotColor, String label) = switch (status) {
      'connected' => (c.connected, 'Live Tunnel Active'),
      'waiting_peer' => (c.warning, 'Waiting for Host'),
      'connecting' => (c.accent, 'Connecting'),
      'error' => (c.danger, 'Connection Error'),
      _ => (c.inkTertiary, 'Idle'),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: dotColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: dotColor,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: dotColor,
              letterSpacing: -0.1,
            ),
          ),
        ],
      ),
    );
  }
}

class _TelemetryTile extends StatelessWidget {
  const _TelemetryTile({
    required this.label,
    required this.value,
    this.onTap,
  });

  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: c.canvas,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: c.inkTertiary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: c.inkPrimary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return content;
    return FluidPressable(onTap: onTap, child: content);
  }
}

class _ChecklistRow extends StatelessWidget {
  const _ChecklistRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.ready,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool ready;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return FluidPressable(
      pressedScale: 0.985,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: c.canvas,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.hairline),
              ),
              child: Icon(icon, size: 17, color: c.inkPrimary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: c.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              ready
                  ? Icons.check_circle_rounded
                  : Icons.chevron_right_rounded,
              size: 19,
              color: ready ? c.connected : c.inkTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

class _SurfaceCard extends StatelessWidget {
  const _SurfaceCard({
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: c.hairline, width: 1),
      ),
      child: child,
    );
  }
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '${bytes}B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)}KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)}MB';
}
