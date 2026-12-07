# Airdraft

Zero-config wireless & over-the-internet Android debugging (`flutter run` + Hot Reload) and instant APK build push.

## Architecture

- `relay/` — Zero-knowledge Go WebSocket relay server (`airdraft-relay`)
- `cli/` — Single-binary Go CLI (`airdraft`) for pairing, LAN/relay ADB tunneling, `flutter run`, and `push`
- `pkg/protocol/` — Wire protocol framing & control messages (multiplexed over WebSocket)
- `pkg/crypto/` — X25519 + ChaCha20-Poly1305 end-to-end encryption helpers
- `app/` — Android Companion App (Flutter UI crafted with Apple Fluid Design principles + Native Kotlin mDNS / Foreground Service / TCP Bridge / PackageInstaller)

## Quick Start

```bash
# 1. Start local or cloud relay
make relay

# 2. Build the CLI
make cli

# 3. Pair with the Airdraft Android app
./bin/airdraft pair

# 4. Connect wirelessly (LAN direct or E2EE relay over internet)
./bin/airdraft connect

# 5. Or push an APK directly to a tester's phone (no developer mode required)
./bin/airdraft push path/to/app-release.apk
```
