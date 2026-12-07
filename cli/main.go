package main

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"net"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"airdraft/pkg/crypto"
	"airdraft/pkg/protocol"
	qrcode "github.com/skip2/go-qrcode"
)

const defaultRelayURL = "wss://airdraft-relay.onrender.com"

func main() {
	if len(os.Args) < 2 {
		printUsage()
		os.Exit(0)
	}

	cmd := os.Args[1]
	args := os.Args[2:]

	var err error
	switch cmd {
	case "pair":
		err = cmdPair(args)
	case "connect":
		err = cmdConnect(args)
	case "run":
		err = cmdRun(args)
	case "push":
		err = cmdPush(args)
	case "devices":
		err = cmdDevices()
	case "help", "-h", "--help":
		printUsage()
		return
	default:
		fmt.Fprintf(os.Stderr, "unknown command: %s\n\n", cmd)
		printUsage()
		os.Exit(1)
	}

	if err != nil {
		fmt.Fprintf(os.Stderr, "\nerror: %v\n", err)
		os.Exit(1)
	}
}

func printUsage() {
	fmt.Println(`Airdraft — Zero-config wireless & over-the-internet Android debugging + instant build push

Usage:
  airdraft pair    [--relay URL]                     Pair a phone via QR code or 6-char room code
  airdraft connect [device] [--port 15555]           Bridge phone's Wireless ADB over LAN or E2EE Relay
  airdraft run     [device] [-- flutter args...]     Connect tunnel & launch flutter run with Hot Reload
  airdraft push    [apk] [--device D] [--note "..."] Push an APK straight to the Airdraft phone app
  airdraft devices                                   List paired Android devices

Environment:
  AIRDRAFT_RELAY   Default relay URL (default: wss://airdraft-relay.onrender.com)`)
}

func resolveRelayURL(flagVal string) string {
	if flagVal != "" {
		return flagVal
	}
	if env := os.Getenv("AIRDRAFT_RELAY"); env != "" {
		return env
	}
	return defaultRelayURL
}

func generateRoomCode() string {
	const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
	b := make([]byte, 6)
	_, _ = rand.Read(b)
	for i := range b {
		b[i] = alphabet[int(b[i])%len(alphabet)]
	}
	return string(b[:3]) + "-" + string(b[3:])
}

func detectLocalIP() string {
	conn, err := net.Dial("udp", "8.8.8.8:80")
	if err != nil {
		return ""
	}
	defer conn.Close()
	if addr, ok := conn.LocalAddr().(*net.UDPAddr); ok {
		return addr.IP.String()
	}
	return ""
}

func cmdPair(args []string) error {
	fs := flag.NewFlagSet("pair", flag.ExitOnError)
	relayFlag := fs.String("relay", "", "relay WebSocket URL")
	_ = fs.Parse(args)

	relayURL := resolveRelayURL(*relayFlag)
	roomCode := generateRoomCode()
	key, err := crypto.GenerateKey()
	if err != nil {
		return err
	}
	encodedKey := crypto.EncodeKey(key)
	hostName, _ := os.Hostname()

	uri := protocol.PairingURI{
		Version: 1,
		Room:    roomCode,
		Key:     encodedKey,
		Relay:   relayURL,
		Host:    hostName,
		LANAddr: detectLocalIP(),
	}
	uriBytes, _ := json.Marshal(uri)
	qrPayload := "airdraft://pair?d=" + string(uriBytes)

	qr, err := qrcode.New(qrPayload, qrcode.Low)
	if err == nil {
		fmt.Println("\nScan this QR code in the Airdraft Android app:")
		fmt.Println(qr.ToSmallString(false))
	}
	fmt.Printf("  Room Code : %s\n", roomCode)
	fmt.Printf("  Relay     : %s\n", relayURL)
	fmt.Printf("  Key (E2EE): %s\n\n", encodedKey)
	fmt.Println("Waiting for your Android device to pair... (Ctrl+C to cancel)")

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	tempDev := PairedDevice{
		ID:       roomCode,
		RoomCode: roomCode,
		Key:      encodedKey,
		RelayURL: relayURL,
	}

	sess, err := DialSession(ctx, tempDev)
	if err != nil {
		return err
	}
	defer sess.Close()

	hello, err := sess.WaitForPeer(ctx)
	if err != nil {
		return err
	}

	cfg, err := LoadConfig()
	if err != nil {
		return err
	}

	devName := hello.DeviceName
	if devName == "" {
		devName = "Android Device"
	}
	saved := PairedDevice{
		ID:             strings.ToLower(strings.ReplaceAll(devName, " ", "-")),
		Name:           devName,
		RoomCode:       roomCode,
		Key:            encodedKey,
		RelayURL:       relayURL,
		LastLANIP:      hello.LANIP,
		LastLANPort:    hello.LANPort,
		AndroidVersion: hello.AndroidVersion,
		PairedAt:       time.Now(),
	}
	cfg.UpsertDevice(saved)
	if err := SaveConfig(cfg); err != nil {
		return err
	}

	fmt.Printf("\n✓ Paired with %s (Android %s)!\n", saved.Name, saved.AndroidVersion)
	fmt.Println("  Waiting for optional 1-Time Live Debug setup on your phone...")
	fmt.Println("  (Press Ctrl+C now if you only need Tester/Push mode or already paired Wireless Debugging.)")

	// Stay connected so Step 3 of the phone's onboarding wizard can auto-run `adb pair`
	// without needing a second CLI command.
	for {
		select {
		case res := <-sess.pairResCh:
			if res.OK {
				fmt.Println("\n✓ All set! Run `airdraft run` or `airdraft push` anytime — zero cables needed.")
				return nil
			}
		case <-ctx.Done():
			fmt.Println("\nSaved pairing! Run `airdraft run` or `airdraft push` anytime.")
			return nil
		case <-sess.closedCh:
			fmt.Println("\nSaved pairing! Run `airdraft run` or `airdraft push` anytime.")
			return nil
		}
	}
}

func cmdConnect(args []string) error {
	fs := flag.NewFlagSet("connect", flag.ExitOnError)
	localPort := fs.Int("port", 15555, "local TCP port for adb connect")
	relayOverride := fs.String("relay", "", "override saved relay URL")
	_ = fs.Parse(args)

	query := fs.Arg(0)
	cfg, err := LoadConfig()
	if err != nil {
		return err
	}
	dev, err := cfg.FindDevice(query)
	if err != nil {
		return err
	}
	if *relayOverride != "" {
		dev.RelayURL = *relayOverride
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	fmt.Printf("Connecting to %s...\n", dev.Name)
	sess, err := DialSession(ctx, *dev)
	if err != nil {
		return err
	}
	defer sess.Close()

	hello, err := sess.WaitForPeer(ctx)
	if err != nil {
		return err
	}

	// Update latest LAN IP if reported.
	if hello.LANIP != "" && hello.LANIP != dev.LastLANIP {
		dev.LastLANIP = hello.LANIP
		dev.LastLANPort = hello.LANPort
		cfg.UpsertDevice(*dev)
		_ = SaveConfig(cfg)
	}

	ln, err := sess.StartADBProxy(*localPort)
	if err != nil {
		return fmt.Errorf("failed to bind localhost:%d: %w", *localPort, err)
	}
	defer ln.Close()

	target := fmt.Sprintf("127.0.0.1:%d", *localPort)
	// Always clear any stale ghost ADB entry from an earlier session on this port.
	_, _ = runADBOutput("disconnect", target)
	if sess.adbPort.Load() == 0 {
		fmt.Println("Warning: phone has not detected a Wireless ADB port yet.")
		fmt.Println("  -> Enable Wireless Debugging on your phone, or tap 'ADB Port' in the Airdraft app to set it manually.")
	}
	if out, err := runADBOutput("connect", target); err != nil {
		fmt.Printf("  ADB connect warning: %v\n", err)
	} else {
		fmt.Printf("  ADB: %s\n", out)
	}
	defer func() { _, _ = runADBOutput("disconnect", target) }()

	fmt.Printf("\n  Connected : %s\n", dev.Name)
	fmt.Printf("  Transport : %s (AES-256-GCM E2EE)\n", sess.mode)
	fmt.Printf("  ADB Target: %s (remote wireless port %d)\n", target, sess.adbPort.Load())
	fmt.Printf("\nReady! Run `flutter run -d %s` in another terminal. Press Ctrl+C to disconnect.\n", target)

	select {
	case <-ctx.Done():
		fmt.Println("\nDisconnecting Airdraft tunnel...")
	case <-sess.closedCh:
		fmt.Println("\nTunnel closed by remote peer.")
	}
	return nil
}

func cmdRun(args []string) error {
	// Split optional `--` args meant for `flutter run`.
	var cliArgs, flutterArgs []string
	for i, a := range args {
		if a == "--" {
			cliArgs = args[:i]
			flutterArgs = args[i+1:]
			break
		}
	}
	if cliArgs == nil && flutterArgs == nil {
		cliArgs = args
	}

	fs := flag.NewFlagSet("run", flag.ExitOnError)
	localPort := fs.Int("port", 15555, "local TCP port for adb connect")
	_ = fs.Parse(cliArgs)

	cfg, err := LoadConfig()
	if err != nil {
		return err
	}
	dev, err := cfg.FindDevice(fs.Arg(0))
	if err != nil {
		return err
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	fmt.Printf("Connecting to %s...\n", dev.Name)
	sess, err := DialSession(ctx, *dev)
	if err != nil {
		return err
	}
	defer sess.Close()

	if _, err := sess.WaitForPeer(ctx); err != nil {
		return err
	}

	ln, err := sess.StartADBProxy(*localPort)
	if err != nil {
		return err
	}
	defer ln.Close()

	target := fmt.Sprintf("127.0.0.1:%d", *localPort)
	tryADBConnect := func() bool {
		_, _ = runADBOutput("disconnect", target)
		out, err := runADBOutput("connect", target)
		if out != "" {
			fmt.Printf("  ADB: %s\n", out)
		}
		if err != nil || !strings.Contains(strings.ToLower(out), "connected to") {
			return false
		}
		// Verify device actually reached online "device" state (not "offline").
		time.Sleep(400 * time.Millisecond)
		state, serr := runADBOutput("-s", target, "get-state")
		return serr == nil && strings.TrimSpace(state) == "device"
	}

	adbConnected := false
	if sess.adbPort.Load() > 0 {
		adbConnected = tryADBConnect()
	}

	// If initial connect failed (e.g. phone just rotated Wireless Debugging port), wait briefly
	// for a fresh port update from the phone before prompting for 1-time pairing.
	if !adbConnected {
		select {
		case <-sess.portUpdateCh:
			time.Sleep(300 * time.Millisecond)
			adbConnected = tryADBConnect()
		case <-time.After(2200 * time.Millisecond):
		case <-ctx.Done():
			return ctx.Err()
		}
	}

	if !adbConnected {
		fmt.Println("\n  Waiting for Wireless Debugging connection (or 1-time pairing):")
		fmt.Println("  • If already paired: make sure Wireless Debugging is ON on your phone (port updates automatically).")
		fmt.Println("  • If first time: open Airdraft -> Guided Setup -> enter the 6-digit code in the notification.")
		fmt.Println("\n  Waiting... (Ctrl+C to cancel)")

	waitPairLoop:
		for {
			select {
			case <-sess.portUpdateCh:
				time.Sleep(300 * time.Millisecond)
				if tryADBConnect() {
					adbConnected = true
					break waitPairLoop
				}
			case res := <-sess.pairResCh:
				if res.OK {
					time.Sleep(1200 * time.Millisecond)
					if tryADBConnect() {
						adbConnected = true
						break waitPairLoop
					}
					time.Sleep(1500 * time.Millisecond)
					if tryADBConnect() {
						adbConnected = true
						break waitPairLoop
					}
				}
			case <-ctx.Done():
				return ctx.Err()
			case <-sess.closedCh:
				return errors.New("tunnel closed while waiting for device")
			}
		}
	}
	defer func() { _, _ = runADBOutput("disconnect", target) }()

	time.Sleep(600 * time.Millisecond)
	fmt.Printf("Tunnel ready (%s, remote ADB port %d) -> launching flutter run -d %s\n\n", sess.mode, sess.adbPort.Load(), target)
	flutterBin := findFlutterBin()
	cmdArgs := append([]string{"run", "-d", target}, flutterArgs...)
	c := exec.CommandContext(ctx, flutterBin, cmdArgs...)
	c.Stdin = os.Stdin
	c.Stdout = os.Stdout
	c.Stderr = os.Stderr
	return c.Run()
}

func cmdPush(args []string) error {
	fs := flag.NewFlagSet("push", flag.ExitOnError)
	deviceFlag := fs.String("device", "", "target paired device")
	nameFlag := fs.String("name", "", "override app display name")
	noteFlag := fs.String("note", "", "release note shown on phone")
	versionFlag := fs.String("version", "", "optional build version label")
	buildFirst := fs.Bool("build", false, "run `flutter build apk --debug` before pushing")
	_ = fs.Parse(args)

	apkPath := fs.Arg(0)
	if *buildFirst {
		fmt.Println("Building debug APK with Flutter...")
		c := exec.Command(findFlutterBin(), "build", "apk", "--debug")
		c.Stdout = os.Stdout
		c.Stderr = os.Stderr
		if err := c.Run(); err != nil {
			return fmt.Errorf("flutter build failed: %w", err)
		}
	}

	if apkPath == "" {
		detected, err := detectAPKPath()
		if err != nil {
			return err
		}
		apkPath = detected
	}

	cfg, err := LoadConfig()
	if err != nil {
		return err
	}
	dev, err := cfg.FindDevice(*deviceFlag)
	if err != nil {
		return err
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	fmt.Printf("Connecting to %s...\n", dev.Name)
	sess, err := DialSession(ctx, *dev)
	if err != nil {
		return err
	}
	defer sess.Close()

	if _, err := sess.WaitForPeer(ctx); err != nil {
		return err
	}

	appName := strings.TrimSpace(*nameFlag)
	if appName == "" {
		appName = inferAppNameFromAPK(apkPath)
	}
	fmt.Printf("Pushing %s (%s) to %s (%s E2EE)...\n", filepath.Base(apkPath), appName, dev.Name, sess.mode)
	return sess.PushAPK(ctx, apkPath, appName, *versionFlag, *noteFlag)
}

func inferAppNameFromAPK(apkPath string) string {
	abs, err := filepath.Abs(apkPath)
	if err != nil {
		return strings.TrimSuffix(filepath.Base(apkPath), filepath.Ext(apkPath))
	}
	// Walk upward looking for pubspec.yaml or settings.gradle to identify the actual project root.
	dir := filepath.Dir(abs)
	for i := 0; i < 8; i++ {
		if raw, err := os.ReadFile(filepath.Join(dir, "pubspec.yaml")); err == nil {
			for _, line := range strings.Split(string(raw), "\n") {
				trimmed := strings.TrimSpace(line)
				if strings.HasPrefix(trimmed, "name:") {
					name := strings.TrimSpace(strings.TrimPrefix(trimmed, "name:"))
					if name != "" {
						return name
					}
				}
			}
			return filepath.Base(dir)
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			break
		}
		dir = parent
	}
	return strings.TrimSuffix(filepath.Base(apkPath), filepath.Ext(apkPath))
}

func cmdDevices() error {
	cfg, err := LoadConfig()
	if err != nil {
		return err
	}
	if len(cfg.Devices) == 0 {
		fmt.Println("No paired devices yet. Run `airdraft pair` to connect your Android phone.")
		return nil
	}
	fmt.Printf("%-20s %-10s %-18s %s\n", "DEVICE", "ROOM", "LAST LAN IP", "RELAY")
	for _, d := range cfg.Devices {
		mark := " "
		if d.ID == cfg.DefaultDevice {
			mark = "*"
		}
		lan := d.LastLANIP
		if lan == "" {
			lan = "-"
		}
		fmt.Printf("%s %-18s %-10s %-18s %s\n", mark, d.Name, d.RoomCode, lan, d.RelayURL)
	}
	return nil
}

func detectAPKPath() (string, error) {
	candidates := []string{
		"build/app/outputs/flutter-apk/app-debug.apk",
		"build/app/outputs/flutter-apk/app-release.apk",
		"app/build/outputs/apk/debug/app-debug.apk",
		"app/build/outputs/apk/release/app-release.apk",
	}
	for _, p := range candidates {
		if _, err := os.Stat(p); err == nil {
			return p, nil
		}
	}
	return "", errors.New("no APK found in default Flutter/Android build paths — pass path explicitly or use --build")
}

func findFlutterBin() string {
	if p, err := exec.LookPath("flutter"); err == nil {
		return p
	}
	home, _ := os.UserHomeDir()
	candidate := filepath.Join(home, "FlutterDev", "flutter", "bin", "flutter")
	if _, err := os.Stat(candidate); err == nil {
		return candidate
	}
	return "flutter"
}

func runADBOutput(args ...string) (string, error) {
	adbBin := "adb"
	if p, err := exec.LookPath("adb"); err == nil {
		adbBin = p
	} else {
		home, _ := os.UserHomeDir()
		candidate := filepath.Join(home, "Library", "Android", "sdk", "platform-tools", "adb")
		if _, err := os.Stat(candidate); err == nil {
			adbBin = candidate
		}
	}
	out, err := exec.Command(adbBin, args...).CombinedOutput()
	trimmed := strings.TrimSpace(string(out))
	if err != nil {
		return trimmed, fmt.Errorf("adb %v failed: %s (%w)", args, trimmed, err)
	}
	return trimmed, nil
}
