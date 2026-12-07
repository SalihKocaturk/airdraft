import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../services/airdraft_bridge.dart';
import '../theme/airdraft_theme.dart';
import 'fluid_pressable.dart';

Future<PairingConfig?> showAirdraftPairSheet(
  BuildContext context, {
  PairingConfig? existing,
  Future<PairingConfig?> Function()? onScanQr,
}) {
  return showModalBottomSheet<PairingConfig>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.42),
    sheetAnimationStyle: const AnimationStyle(
      duration: Duration(milliseconds: 280),
      reverseDuration: Duration(milliseconds: 210),
      curve: AirdraftMotion.easeDrawer,
      reverseCurve: AirdraftMotion.easeOut,
    ),
    builder: (ctx) => _PairSheetContent(existing: existing, onScanQr: onScanQr),
  );
}

class _PairSheetContent extends StatefulWidget {
  const _PairSheetContent({this.existing, this.onScanQr});

  final PairingConfig? existing;
  final Future<PairingConfig?> Function()? onScanQr;

  @override
  State<_PairSheetContent> createState() => _PairSheetContentState();
}

class _PairSheetContentState extends State<_PairSheetContent> {
  late final TextEditingController _roomCtrl;
  late final TextEditingController _keyCtrl;
  late final TextEditingController _relayCtrl;
  late final TextEditingController _hostCtrl;
  String? _inlineError;

  @override
  void initState() {
    super.initState();
    _roomCtrl = TextEditingController(text: widget.existing?.roomCode ?? '');
    _keyCtrl = TextEditingController(text: widget.existing?.key ?? '');
    _relayCtrl = TextEditingController(
      text: widget.existing?.relayUrl ?? 'wss://airdraft-relay.onrender.com',
    );
    _hostCtrl = TextEditingController(
      text: widget.existing?.hostName ?? 'My Mac',
    );
  }

  @override
  void dispose() {
    _roomCtrl.dispose();
    _keyCtrl.dispose();
    _relayCtrl.dispose();
    _hostCtrl.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text?.trim() ?? '';
    if (raw.isEmpty) {
      setState(() => _inlineError = 'Clipboard is empty.');
      return;
    }
    final parsed = PairingConfig.tryParseUri(raw);
    if (parsed != null) {
      _roomCtrl.text = parsed.roomCode;
      _keyCtrl.text = parsed.key;
      _relayCtrl.text = parsed.relayUrl;
      _hostCtrl.text = parsed.hostName;
      setState(() => _inlineError = null);
      HapticFeedback.mediumImpact();
    } else {
      setState(
        () => _inlineError =
            'Clipboard does not contain an airdraft://pair URI.',
      );
    }
  }

  void _submit() {
    final room = _roomCtrl.text.trim().toUpperCase();
    final key = _keyCtrl.text.trim();
    final relay = _relayCtrl.text.trim();
    final host = _hostCtrl.text.trim().isEmpty
        ? 'Paired Computer'
        : _hostCtrl.text.trim();

    if (room.isEmpty || key.isEmpty || relay.isEmpty) {
      setState(
        () => _inlineError = 'Room code, E2EE key, and relay URL are required.',
      );
      HapticFeedback.heavyImpact();
      return;
    }
    if (!relay.startsWith('ws://') && !relay.startsWith('wss://')) {
      setState(() => _inlineError = 'Relay URL must start with ws:// or wss://');
      return;
    }

    HapticFeedback.mediumImpact();
    Navigator.of(context).pop(
      PairingConfig(
        roomCode: room,
        key: key,
        relayUrl: relay,
        hostName: host,
        manualAdbPort: widget.existing?.manualAdbPort ?? 0,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final safeBottom = MediaQuery.paddingOf(context).bottom;

    return RepaintBoundary(
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: Container(
          padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + safeBottom),
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(28),
            ),
            border: Border(top: BorderSide(color: c.hairline, width: 1)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 32,
                offset: const Offset(0, -6),
              ),
            ],
          ),
          child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: c.inkTertiary.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Pair Computer',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      FluidPressable(
                        onTap: _pasteFromClipboard,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: c.accent.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.content_paste_rounded,
                                size: 15,
                                color: c.accent,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                'Paste URI',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: c.accent,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Scan the QR shown by `airdraft pair`, or edit connection settings manually.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  if (widget.onScanQr != null) ...[
                    const SizedBox(height: 16),
                    FluidPressable(
                      onTap: () async {
                        final scanned = await widget.onScanQr!();
                        if (scanned != null && context.mounted) {
                          Navigator.of(context).pop();
                        }
                      },
                      child: Container(
                        width: double.infinity,
                        height: 48,
                        decoration: BoxDecoration(
                          color: c.accent.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: c.accent.withValues(alpha: 0.25),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.qr_code_scanner_rounded,
                              size: 18,
                              color: c.accent,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Scan QR Code',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: c.accent,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  _LabeledInput(
                    label: 'Room Code',
                    hint: 'K7M-4NP',
                    controller: _roomCtrl,
                    monospace: true,
                    textCapitalization: TextCapitalization.characters,
                  ),
                  const SizedBox(height: 12),
                  _LabeledInput(
                    label: 'E2EE Secret Key',
                    hint: 'Base64url key from CLI',
                    controller: _keyCtrl,
                    monospace: true,
                  ),
                  const SizedBox(height: 12),
                  _LabeledInput(
                    label: 'Relay URL',
                    hint: 'wss://relay.airdraft.dev or ws://<mac-ip>:8443',
                    controller: _relayCtrl,
                    monospace: true,
                    keyboardType: TextInputType.url,
                  ),
                  const SizedBox(height: 12),
                  _LabeledInput(
                    label: 'Computer Label',
                    hint: 'MacBook Pro',
                    controller: _hostCtrl,
                  ),
                  if (_inlineError != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _inlineError!,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: c.danger,
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  FluidPressable(
                    onTap: _submit,
                    child: Container(
                      width: double.infinity,
                      height: 52,
                      decoration: BoxDecoration(
                        color: c.inkPrimary,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Center(
                        child: Text(
                          'Save & Connect Tunnel',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: c.surface,
                            letterSpacing: -0.2,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
    );
  }
}

class _LabeledInput extends StatelessWidget {
  const _LabeledInput({
    required this.label,
    required this.hint,
    required this.controller,
    this.monospace = false,
    this.textCapitalization = TextCapitalization.none,
    this.keyboardType = TextInputType.text,
  });

  final String label;
  final String hint;
  final TextEditingController controller;
  final bool monospace;
  final TextCapitalization textCapitalization;
  final TextInputType keyboardType;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: c.inkSecondary,
            letterSpacing: 0.1,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          autocorrect: false,
          enableSuggestions: !monospace,
          textCapitalization: textCapitalization,
          keyboardType: keyboardType,
          style: TextStyle(
            fontSize: 16, // minimum 16px prevents mobile input discomfort
            fontFamily: monospace ? 'monospace' : null,
            color: c.inkPrimary,
            fontFeatures: monospace
                ? const [FontFeature.tabularFigures()]
                : null,
          ),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(color: c.inkTertiary, fontSize: 15),
            filled: true,
            fillColor: c.canvas,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 13,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: c.hairline),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: c.hairline),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: c.accent, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }
}
