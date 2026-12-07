import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/airdraft_bridge.dart';
import '../theme/airdraft_theme.dart';
import '../widgets/fluid_pressable.dart';
import '../widgets/pair_sheet.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.controller,
    required this.onFinished,
  });

  final AirdraftBridgeController controller;
  final VoidCallback onFinished;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen>
    with WidgetsBindingObserver {
  final PageController _pageCtrl = PageController();
  bool _isDeveloper = true;
  int _stepIndex = 0;

  AirdraftBridgeController get _ctrl => widget.controller;

  int get _totalSteps => _isDeveloper ? 4 : 3;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ctrl.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onControllerChanged);
    WidgetsBinding.instance.removeObserver(this);
    _pageCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _ctrl.refreshDeviceInfo();
    }
  }

  void _onControllerChanged() {
    if (!mounted) return;
    // Auto-advance from Step 3 (Live Debug) once 6-digit notification pairing succeeds
    if (_isDeveloper && _stepIndex == 2 && _ctrl.adbPaired) {
      Future<void>.delayed(const Duration(milliseconds: 550), () {
        if (mounted && _stepIndex == 2) {
          _goToStep(3);
        }
      });
    }
  }

  void _goToStep(int index) {
    final target = index.clamp(0, _totalSteps - 1);
    setState(() => _stepIndex = target);
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (reduced) {
      _pageCtrl.jumpToPage(target);
    } else {
      _pageCtrl.animateToPage(
        target,
        duration: const Duration(milliseconds: 280),
        curve: AirdraftMotion.easeOut,
      );
    }
  }

  Future<void> _scanQrAndAdvance() async {
    final paired = await _ctrl.scanQrAndPair();
    if (paired != null && mounted) {
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (mounted) _goToStep(2);
    }
  }

  Future<void> _openManualPair() async {
    final res = await showAirdraftPairSheet(
      context,
      existing: _ctrl.pairing,
      onScanQr: _ctrl.scanQrAndPair,
    );
    if (res != null && mounted) {
      await _ctrl.saveAndConnect(res);
      if (mounted) _goToStep(2);
    }
  }

  Future<void> _finish() async {
    HapticFeedback.mediumImpact();
    await _ctrl.setOnboardingDone(true);
    widget.onFinished();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    final steps = <Widget>[
      RepaintBoundary(child: _buildRoleStep(c)),
      RepaintBoundary(child: _buildPairStep(c)),
      if (_isDeveloper) RepaintBoundary(child: _buildLiveDebugStep(c)),
      RepaintBoundary(child: _buildFinishStep(c)),
    ];

    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final progress = (_stepIndex + 1) / _totalSteps;
        return Scaffold(
          backgroundColor: c.canvas,
          body: Column(
            children: [
              // Top navigation & segmented progress bar
              Padding(
                padding: EdgeInsets.fromLTRB(20, topInset + 14, 20, 8),
                child: Column(
                  children: [
                    Row(
                      children: [
                        if (_stepIndex > 0)
                          FluidPressable(
                            onTap: () => _goToStep(_stepIndex - 1),
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: c.surface,
                                shape: BoxShape.circle,
                                border: Border.all(color: c.hairline),
                              ),
                              child: Icon(
                                Icons.arrow_back_rounded,
                                size: 17,
                                color: c.inkPrimary,
                              ),
                            ),
                          )
                        else
                          const SizedBox(width: 34, height: 34),
                        const Spacer(),
                        Text(
                          'Step ${_stepIndex + 1} of $_totalSteps',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: c.inkSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const Spacer(),
                        FluidPressable(
                          onTap: _finish,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 4,
                            ),
                            child: Text(
                              'Skip',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: c.inkSecondary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Container(
                        height: 4,
                        width: double.infinity,
                        color: c.hairline,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: AnimatedFractionallySizedBox(
                            duration: AirdraftMotion.uiStandard,
                            curve: AirdraftMotion.easeOut,
                            widthFactor: progress,
                            child: Container(
                              decoration: BoxDecoration(
                                color: c.inkPrimary,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Guided pages
              Expanded(
                child: PageView(
                  controller: _pageCtrl,
                  physics: const NeverScrollableScrollPhysics(),
                  children: steps,
                ),
              ),

              SizedBox(height: bottomInset + 12),
            ],
          ),
        );
      },
    );
  }

  Widget _buildRoleStep(AirdraftColors c) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Welcome to Airdraft',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 8),
          Text(
            'Choose how you will use this phone. You can switch or change settings anytime.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 24),
          _ModeChoiceCard(
            icon: Icons.bolt_rounded,
            title: 'Developer',
            subtitle:
                'Run `flutter run` with Hot Reload over Wi-Fi or 4G/5G, plus receive instant APK builds.',
            selected: _isDeveloper,
            onTap: () => setState(() => _isDeveloper = true),
          ),
          const SizedBox(height: 12),
          _ModeChoiceCard(
            icon: Icons.layers_rounded,
            title: 'Tester / Client',
            subtitle:
                'Receive & install test APKs with 1 tap. No Developer Options or ADB setup needed.',
            selected: !_isDeveloper,
            onTap: () => setState(() => _isDeveloper = false),
          ),
          const Spacer(),
          _PrimaryButton(
            label: 'Continue',
            onTap: () => _goToStep(1),
          ),
        ],
      ),
    );
  }

  Widget _buildPairStep(AirdraftColors c) {
    final alreadyPaired = _ctrl.pairing != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Pair Your Computer',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 8),
          Text(
            'Run this command in your computer terminal, then point your camera at the QR code.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 20),

          // Crisp Terminal Preview Card
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: c.hairline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _WindowDot(color: c.inkTertiary.withValues(alpha: 0.35)),
                    const SizedBox(width: 6),
                    _WindowDot(color: c.inkTertiary.withValues(alpha: 0.35)),
                    const SizedBox(width: 6),
                    _WindowDot(color: c.inkTertiary.withValues(alpha: 0.35)),
                    const Spacer(),
                    Text(
                      'Terminal',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: c.inkTertiary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  '\$ airdraft pair',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: c.inkPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Keep this terminal open until setup finishes.',
                  style: TextStyle(fontSize: 12.5, color: c.inkSecondary),
                ),
              ],
            ),
          ),

          if (alreadyPaired) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: c.connected.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: c.connected.withValues(alpha: 0.25)),
              ),
              child: Row(
                children: [
                  Icon(Icons.check_circle_rounded, size: 18, color: c.connected),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Paired with ${_ctrl.pairing!.hostName} (${_ctrl.pairing!.roomCode})',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: c.connected,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          if (_ctrl.errorMessage != null) ...[
            const SizedBox(height: 12),
            Text(
              _ctrl.errorMessage!,
              style: TextStyle(fontSize: 13, color: c.danger),
            ),
          ],

          const Spacer(),
          _PrimaryButton(
            icon: Icons.qr_code_scanner_rounded,
            label: alreadyPaired ? 'Scan New QR Code' : 'Scan QR Code',
            onTap: _scanQrAndAdvance,
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              FluidPressable(
                onTap: _openManualPair,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Text(
                    'Enter manually',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: c.inkSecondary,
                    ),
                  ),
                ),
              ),
              if (alreadyPaired) ...[
                Text('•', style: TextStyle(color: c.inkTertiary)),
                FluidPressable(
                  onTap: () => _goToStep(2),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: Text(
                      'Use existing pairing',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: c.accent,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLiveDebugStep(AirdraftColors c) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '1-Time Live Debug',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 8),
          Text(
            'Android requires a one-time Wireless Debugging approval so `flutter run` works without a cable.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 20),

          // Numbered Visual Guide Card
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: c.hairline),
            ),
            child: Column(
              children: const [
                _NumberedStepRow(
                  number: '1',
                  title: 'Tap "Open Wireless Debugging" below',
                  detail: 'Allow Airdraft notifications if asked.',
                ),
                SizedBox(height: 16),
                _NumberedStepRow(
                  number: '2',
                  title: 'Open Wireless Debugging',
                  detail:
                      'Turn it ON, then tap "Pair device with pairing code".',
                ),
                SizedBox(height: 16),
                _NumberedStepRow(
                  number: '3',
                  title: 'Enter the 6-digit code in our notification',
                  detail:
                      'Airdraft pops a banner at the top — type the code and tap Send. Done forever!',
                ),
              ],
            ),
          ),

          if (_ctrl.adbPaired) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: c.connected.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: c.connected.withValues(alpha: 0.25)),
              ),
              child: Row(
                children: [
                  Icon(Icons.check_circle_rounded, size: 18, color: c.connected),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Wireless Debugging paired automatically!',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: c.connected,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ] else if (_ctrl.pairNotice != null) ...[
            const SizedBox(height: 12),
            Text(
              _ctrl.pairNotice!,
              style: TextStyle(fontSize: 13, color: c.accent, height: 1.35),
            ),
          ],

          const Spacer(),
          _PrimaryButton(
            icon: Icons.developer_mode_rounded,
            label: _ctrl.adbPaired
                ? 'Continue'
                : 'Open Wireless Debugging',
            onTap: _ctrl.adbPaired
                ? () => _goToStep(3)
                : _ctrl.startAutoAdbPair,
          ),
          const SizedBox(height: 10),
          Center(
            child: FluidPressable(
              onTap: () => _goToStep(3),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Text(
                  _ctrl.adbPaired
                      ? 'Re-pair another time'
                      : 'Already paired or skip for now',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: c.inkSecondary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFinishStep(AirdraftColors c) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Ready to Fly',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 8),
          Text(
            'One last quick check so `airdraft push` can install APKs directly on your phone.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 22),

          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: c.hairline),
            ),
            child: Column(
              children: [
                _SummaryRow(
                  icon: Icons.laptop_mac_rounded,
                  title: 'Computer Paired',
                  subtitle: _ctrl.pairing != null
                      ? '${_ctrl.pairing!.hostName} • E2EE encrypted'
                      : 'Not paired yet',
                  done: _ctrl.pairing != null,
                ),
                if (_isDeveloper) ...[
                  Divider(height: 1, indent: 56, color: c.hairline),
                  _SummaryRow(
                    icon: Icons.bolt_rounded,
                    title: 'Live Debug (Wireless ADB)',
                    subtitle: _ctrl.adbPaired
                        ? 'Paired — ready for `airdraft run`'
                        : 'Can be completed anytime from Home',
                    done: _ctrl.adbPaired,
                  ),
                ],
                Divider(height: 1, indent: 56, color: c.hairline),
                _SummaryRow(
                  icon: Icons.system_update_alt_rounded,
                  title: 'Install Pushed APKs',
                  subtitle: _ctrl.canInstallPackages
                      ? 'Permission granted'
                      : 'Tap to allow Airdraft to install test builds',
                  done: _ctrl.canInstallPackages,
                  onTap: _ctrl.canInstallPackages
                      ? null
                      : _ctrl.openInstallPermission,
                ),
              ],
            ),
          ),

          const Spacer(),
          if (!_ctrl.canInstallPackages) ...[
            FluidPressable(
              onTap: _ctrl.openInstallPermission,
              child: Container(
                width: double.infinity,
                height: 50,
                decoration: BoxDecoration(
                  color: c.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: c.accent.withValues(alpha: 0.25)),
                ),
                child: Center(
                  child: Text(
                    'Allow APK Installs',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: c.accent,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          _PrimaryButton(
            label: 'Start Using Airdraft',
            onTap: _finish,
          ),
        ],
      ),
    );
  }
}

class _ModeChoiceCard extends StatelessWidget {
  const _ModeChoiceCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return FluidPressable(
      onTap: onTap,
      child: AnimatedContainer(
        duration: AirdraftMotion.uiFast,
        curve: AirdraftMotion.easeOut,
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? c.inkPrimary : c.hairline,
            width: selected ? 1.8 : 1,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: selected ? c.inkPrimary : c.canvas,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                icon,
                size: 20,
                color: selected ? c.surface : c.inkPrimary,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(subtitle, style: Theme.of(context).textTheme.bodyMedium),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              size: 20,
              color: selected ? c.inkPrimary : c.inkTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

class _NumberedStepRow extends StatelessWidget {
  const _NumberedStepRow({
    required this.number,
    required this.title,
    required this.detail,
  });

  final String number;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: c.inkPrimary,
            shape: BoxShape.circle,
          ),
          child: Center(
            child: Text(
              number,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: c.surface,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 3),
              Text(detail, style: Theme.of(context).textTheme.bodyMedium),
            ],
          ),
        ),
      ],
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.done,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool done;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final body = Padding(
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
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 12.5, color: c.inkSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(
            done ? Icons.check_circle_rounded : Icons.chevron_right_rounded,
            size: 19,
            color: done ? c.connected : c.inkTertiary,
          ),
        ],
      ),
    );
    if (onTap == null) return body;
    return FluidPressable(pressedScale: 0.985, onTap: onTap, child: body);
  }
}

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({
    required this.label,
    required this.onTap,
    this.icon,
  });

  final String label;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return FluidPressable(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        height: 52,
        decoration: BoxDecoration(
          color: c.inkPrimary,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 18, color: c.surface),
              const SizedBox(width: 8),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.2,
                color: c.surface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WindowDot extends StatelessWidget {
  const _WindowDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 9,
      height: 9,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
    );
  }
}
