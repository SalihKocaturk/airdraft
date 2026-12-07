<p align="center">
  <img src="app/assets/icon_512.png" width="112" height="112" alt="Airdraft Icon" style="border-radius: 24px;" />
</p>

<h1 align="center">Airdraft</h1>

<p align="center">
  <strong>Zero-config wireless & over-the-internet Android debugging (<code>flutter run</code> + Hot Reload) and instant E2EE APK build push.</strong>
</p>

---

## Why Airdraft?

Stop juggling USB cables, constantly changing Wireless ADB ports, VPN setups, and console uploads. Airdraft combines two workflows into one encrypted CLI + Android Companion App:

1. **Live Debug Mode (Developers):** Stream `flutter run`, **Hot Reload**, DevTools, and `logcat` wirelessly over Wi-Fi or 4G/5G — with automatic mDNS Wireless ADB port discovery and a 1-time guided notification pairing wizard (no manual `adb pair` commands).
2. **Instant Push Mode (Testers & Clients):** Push debug/release APKs directly from your terminal (`airdraft push --build`) with SHA-256 integrity verification, 1-tap install, and local build rollback — **no Developer Options required**.

## Security Model

- **End-to-End Encrypted (AES-256-GCM)** inside **TLS 1.3 (`wss://`)** — the relay server is strictly zero-knowledge and cannot read or tamper with ADB traffic or APKs.
- **Secret-bound Room Tokens:** Room IDs are derived from `SHA-256(roomCode + 256-bit key)`, preventing enumeration or hijacking.
- **Always-On Kill Switch:** Persistent Android notification displays active tunnel state with a 1-tap **Disconnect** button.
- **Hardened Relay Container:** `FROM scratch`, non-root (`UID 65532`), read-only filesystem, IP connection limits, and CSWSH origin filtering.

## Repository Layout

- `cli/` — Single-binary Go CLI (`airdraft`) for `pair`, `connect`, `run`, `push`, and `devices`
- `relay/` — Zero-knowledge Go WebSocket relay server (`airdraft-relay`) + hardened `Dockerfile`
- `pkg/protocol/` — Multiplexed binary frame protocol (`HELLO`, `PING/PONG`, `TCP_*`, `PUSH_*`, `ADB_PAIR_*`)
- `pkg/crypto/` — AES-256-GCM authenticated encryption & key/token derivation
- `app/` — Android Companion App (120Hz Flutter UI crafted with Apple Fluid Design principles + Native Kotlin mDNS, Foreground Service, ordered FIFO TCP bridge, ML Kit auto-zoom QR scanner, and `FileProvider` APK installer)
- `deploy/` — Ready-to-run Oracle Cloud / VPS `docker-compose.yml` + Caddy auto-TLS (`Caddyfile`)
- `render.yaml` — 1-click free Frankfurt cloud relay blueprint for Render.com

## Quick Start

```bash
# 1. Build & install the CLI
make cli
cp bin/airdraft ~/.local/bin/airdraft

# 2. Pair your Android phone (scan the QR in the Airdraft app)
airdraft pair

# 3. Run Flutter with Hot Reload wirelessly (no cable!)
airdraft run

# 4. Or push an APK straight to any paired tester's phone
airdraft push --build --note "v1.0.4 build"
```

## Self-Hosting the Relay

Deploy your own zero-knowledge relay in 1 click on Render (Frankfurt Free Tier) or via Docker + Caddy on any VPS:

```bash
cd deploy
AIRDRAFT_DOMAIN=relay.yourdomain.com docker compose up -d --build
```
