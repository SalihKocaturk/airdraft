import 'package:flutter_test/flutter_test.dart';

import 'package:airdraft_app/main.dart';
import 'package:airdraft_app/services/airdraft_bridge.dart';

void main() {
  testWidgets('Airdraft home renders Tunnel and Builds controls', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const AirdraftApp());
    await tester.pumpAndSettle();

    expect(find.text('Airdraft'), findsOneWidget);
    expect(find.text('Tunnel'), findsOneWidget);
    expect(find.text('Builds'), findsOneWidget);
    expect(find.text('No Computer Paired'), findsOneWidget);
  });

  test('PairingConfig parses airdraft://pair URI cleanly', () {
    const uri =
        'airdraft://pair?d={"v":1,"r":"K7M-4NP","k":"secret123","u":"ws://127.0.0.1:8443","h":"Salih MacBook"}';
    final parsed = PairingConfig.tryParseUri(uri);
    expect(parsed, isNotNull);
    expect(parsed!.roomCode, 'K7M-4NP');
    expect(parsed.key, 'secret123');
    expect(parsed.relayUrl, 'ws://127.0.0.1:8443');
    expect(parsed.hostName, 'Salih MacBook');
  });
}
