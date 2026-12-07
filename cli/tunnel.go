package main

import (
	"context"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"airdraft/pkg/crypto"
	"airdraft/pkg/protocol"
	"github.com/gorilla/websocket"
)

type TransportMode string

const (
	TransportLAN   TransportMode = "LAN"
	TransportRelay TransportMode = "Relay"
)

type Session struct {
	dev     PairedDevice
	cipher  *crypto.Cipher
	conn    *websocket.Conn
	writeMu sync.Mutex

	mode      TransportMode
	peerHello *protocol.HelloPayload
	adbPort   atomic.Int32
	latencyMs atomic.Int64

	nextStreamID atomic.Uint32
	streamsMu    sync.RWMutex
	streams      map[uint32]*tcpStream

	pushAckCh    chan protocol.PushAckPayload
	pairResCh    chan protocol.ADBPairResultPayload
	portUpdateCh chan int
	helloCh      chan protocol.HelloPayload
	readyCh   chan struct{}
	readyOnce sync.Once
	closedCh  chan struct{}
	closeOnce sync.Once
}

type tcpStream struct {
	id     uint32
	conn   net.Conn
	openCh chan error
	once   sync.Once
}

func DialSession(ctx context.Context, dev PairedDevice) (*Session, error) {
	keyBytes, err := crypto.DecodeKey(dev.Key)
	if err != nil {
		return nil, fmt.Errorf("invalid pairing key: %w", err)
	}
	c, err := crypto.NewCipher(keyBytes)
	if err != nil {
		return nil, err
	}

	var conn *websocket.Conn
	var mode TransportMode

	// 1. Try direct LAN connection first (sub-800ms fast path).
	if dev.LastLANIP != "" && dev.LastLANPort > 0 {
		lanURL := fmt.Sprintf("ws://%s:%d/v1/direct", dev.LastLANIP, dev.LastLANPort)
		lanDialer := websocket.Dialer{HandshakeTimeout: 800 * time.Millisecond}
		if ws, _, err := lanDialer.DialContext(ctx, lanURL, nil); err == nil {
			conn = ws
			mode = TransportLAN
		}
	}

	// 2. Fallback to zero-knowledge E2EE Relay over the internet.
	if conn == nil {
		relayBase := strings.TrimRight(dev.RelayURL, "/")
		token := crypto.RoomToken(dev.RoomCode, dev.Key)
		wsURL := fmt.Sprintf("%s/v1/room/%s?role=host", relayBase, token)
		dialer := websocket.Dialer{HandshakeTimeout: 45 * time.Second}

		// Show a calm cold-start notice only if the relay takes >2.5s to wake up.
		wakeDone := make(chan struct{})
		go func() {
			t := time.NewTimer(2500 * time.Millisecond)
			defer t.Stop()
			select {
			case <-t.C:
				fmt.Println("  Waking cloud relay (~15-25s on first connect)...")
			case <-wakeDone:
			case <-ctx.Done():
			}
		}()

		ws, _, err := dialer.DialContext(ctx, wsURL, nil)
		close(wakeDone)
		if err != nil {
			return nil, fmt.Errorf("failed to connect to relay (%s): %w", relayBase, err)
		}
		conn = ws
		mode = TransportRelay
	}

	s := &Session{
		dev:       dev,
		cipher:    c,
		conn:      conn,
		mode:      mode,
		streams:      make(map[uint32]*tcpStream),
		pushAckCh:    make(chan protocol.PushAckPayload, 64),
		pairResCh:    make(chan protocol.ADBPairResultPayload, 4),
		portUpdateCh: make(chan int, 8),
		helloCh:      make(chan protocol.HelloPayload, 1),
		readyCh:   make(chan struct{}),
		closedCh:  make(chan struct{}),
	}

	if mode == TransportLAN {
		s.markReady()
	}

	go s.readLoop()
	go s.pingLoop()

	return s, nil
}

func (s *Session) markReady() {
	s.readyOnce.Do(func() {
		close(s.readyCh)
		_ = s.sendHello()
	})
}

func (s *Session) Close() {
	s.closeOnce.Do(func() {
		close(s.closedCh)
		_ = s.conn.Close()
		s.streamsMu.Lock()
		for id, st := range s.streams {
			_ = st.conn.Close()
			delete(s.streams, id)
		}
		s.streamsMu.Unlock()
	})
}

func (s *Session) WaitForPeer(ctx context.Context) (protocol.HelloPayload, error) {
	select {
	case <-s.readyCh:
	case <-s.closedCh:
		return protocol.HelloPayload{}, errors.New("connection closed while waiting for peer")
	case <-ctx.Done():
		return protocol.HelloPayload{}, ctx.Err()
	}

	select {
	case hello := <-s.helloCh:
		return hello, nil
	case <-s.closedCh:
		return protocol.HelloPayload{}, errors.New("connection closed before HELLO handshake")
	case <-ctx.Done():
		return protocol.HelloPayload{}, ctx.Err()
	}
}

func (s *Session) SendFrame(f protocol.Frame) error {
	sealed, err := s.cipher.Seal(f.Marshal())
	if err != nil {
		return err
	}
	s.writeMu.Lock()
	defer s.writeMu.Unlock()
	_ = s.conn.SetWriteDeadline(time.Now().Add(15 * time.Second))
	return s.conn.WriteMessage(websocket.BinaryMessage, sealed)
}

func (s *Session) sendHello() error {
	hostName, _ := os.Hostname()
	if hostName == "" {
		hostName = "Airdraft Host"
	}
	f, err := protocol.NewJSONFrame(protocol.FrameHello, 0, protocol.HelloPayload{
		Role:         "host",
		DeviceName:   hostName,
		Platform:     "darwin",
		Capabilities: []string{"adb", "push"},
	})
	if err != nil {
		return err
	}
	return s.SendFrame(f)
}

func (s *Session) pingLoop() {
	ticker := time.NewTicker(5 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-s.closedCh:
			return
		case <-ticker.C:
			select {
			case <-s.readyCh:
				buf := make([]byte, 8)
				binary.BigEndian.PutUint64(buf, uint64(time.Now().UnixNano()))
				_ = s.SendFrame(protocol.Frame{Type: protocol.FramePing, StreamID: 0, Payload: buf})
			default:
			}
		}
	}
}

func (s *Session) readLoop() {
	defer s.Close()
	for {
		msgType, data, err := s.conn.ReadMessage()
		if err != nil {
			return
		}
		if msgType == websocket.TextMessage {
			var ev protocol.RelayEvent
			if err := json.Unmarshal(data, &ev); err == nil {
				switch ev.Type {
				case "peer_joined":
					s.markReady()
				case "peer_left":
					fmt.Println("\n[airdraft] phone disconnected from relay — waiting for reconnect...")
				}
			}
			continue
		}
		if msgType != websocket.BinaryMessage {
			continue
		}

		plain, err := s.cipher.Open(data)
		if err != nil {
			// Ignore frames that fail AES-GCM authentication.
			continue
		}
		frame, err := protocol.UnmarshalFrame(plain)
		if err != nil {
			continue
		}
		s.handleFrame(frame)
	}
}

func (s *Session) handleFrame(f protocol.Frame) {
	switch f.Type {
	case protocol.FrameHello:
		var hello protocol.HelloPayload
		if err := json.Unmarshal(f.Payload, &hello); err == nil {
			s.peerHello = &hello
			if hello.ADBPort > 0 {
				s.adbPort.Store(int32(hello.ADBPort))
			}
			select {
			case s.helloCh <- hello:
			default:
			}
		}
	case protocol.FramePing:
		_ = s.SendFrame(protocol.Frame{Type: protocol.FramePong, StreamID: 0, Payload: f.Payload})
	case protocol.FramePong:
		if len(f.Payload) == 8 {
			sentNs := int64(binary.BigEndian.Uint64(f.Payload))
			rtt := time.Since(time.Unix(0, sentNs)).Milliseconds()
			if rtt >= 0 {
				s.latencyMs.Store(rtt)
			}
		}
	case protocol.FrameADBPortUpdate:
		var upd protocol.ADBPortUpdatePayload
		if err := json.Unmarshal(f.Payload, &upd); err == nil && upd.Port > 0 {
			s.adbPort.Store(int32(upd.Port))
			fmt.Printf("[airdraft] Wireless ADB port auto-updated -> %d\n", upd.Port)
			select {
			case s.portUpdateCh <- upd.Port:
			default:
			}
		}
	case protocol.FrameTCPOpenOK:
		s.streamsMu.RLock()
		st := s.streams[f.StreamID]
		s.streamsMu.RUnlock()
		if st != nil {
			st.once.Do(func() { st.openCh <- nil })
		}
	case protocol.FrameTCPData:
		s.streamsMu.RLock()
		st := s.streams[f.StreamID]
		s.streamsMu.RUnlock()
		if st != nil {
			if _, err := st.conn.Write(f.Payload); err != nil {
				s.closeStream(f.StreamID, true)
			}
		}
	case protocol.FrameTCPClose:
		s.streamsMu.RLock()
		st := s.streams[f.StreamID]
		s.streamsMu.RUnlock()
		if st != nil {
			msg := strings.TrimSpace(string(f.Payload))
			if msg == "" {
				msg = "remote stream closed"
			}
			st.once.Do(func() { st.openCh <- errors.New(msg) })
			s.closeStream(f.StreamID, false)
		}
	case protocol.FramePushAck:
		var ack protocol.PushAckPayload
		if err := json.Unmarshal(f.Payload, &ack); err == nil {
			select {
			case s.pushAckCh <- ack:
			default:
			}
		}
	case protocol.FrameADBPairReq:
		var req protocol.ADBPairRequestPayload
		if err := json.Unmarshal(f.Payload, &req); err == nil && req.PairPort > 0 && req.Code != "" {
			go s.handleAutoADBPair(req)
		}
	}
}

// handleAutoADBPair opens a temporary local TCP bridge to the phone's Wireless Debugging
// pairing port and executes `adb pair` automatically over the E2EE tunnel.
func (s *Session) handleAutoADBPair(req protocol.ADBPairRequestPayload) {
	fmt.Printf("\n[airdraft] Received 6-digit Wireless Debugging code from phone — running automatic adb pair...\n")
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		s.sendPairResult(false, "failed to open local pair proxy: "+err.Error())
		return
	}
	defer ln.Close()

	go func() {
		for {
			conn, err := ln.Accept()
			if err != nil {
				return
			}
			go s.bridgeTCPConnToTarget(conn, "pair", req.PairPort)
		}
	}()

	addr := ln.Addr().String()
	out, pairErr := runADBOutput("pair", addr, strings.TrimSpace(req.Code))
	ok := pairErr == nil && strings.Contains(strings.ToLower(out), "successfully paired")
	msg := out
	if msg == "" && pairErr != nil {
		msg = pairErr.Error()
	}
	if ok {
		fmt.Printf("[airdraft] Wireless Debugging paired automatically! (%s)\n", msg)
	} else {
		fmt.Printf("[airdraft] Automatic adb pair failed: %s\n", msg)
	}
	s.sendPairResult(ok, msg)
}

func (s *Session) sendPairResult(ok bool, msg string) {
	res := protocol.ADBPairResultPayload{OK: ok, Message: msg}
	if f, err := protocol.NewJSONFrame(protocol.FrameADBPairResult, 0, res); err == nil {
		_ = s.SendFrame(f)
	}
	select {
	case s.pairResCh <- res:
	default:
	}
}

func (s *Session) closeStream(id uint32, notifyPeer bool) {
	s.streamsMu.Lock()
	st, ok := s.streams[id]
	if ok {
		delete(s.streams, id)
	}
	s.streamsMu.Unlock()
	if ok {
		_ = st.conn.Close()
		if notifyPeer {
			_ = s.SendFrame(protocol.Frame{Type: protocol.FrameTCPClose, StreamID: id})
		}
	}
}

// StartADBProxy opens a local TCP listener (e.g. 127.0.0.1:15555) and forwards every incoming
// ADB / Flutter VM Service connection through the E2EE tunnel to the Android device.
func (s *Session) StartADBProxy(localPort int) (net.Listener, error) {
	ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", localPort))
	if err != nil {
		return nil, err
	}

	go func() {
		defer ln.Close()
		for {
			conn, err := ln.Accept()
			if err != nil {
				return
			}
			go s.bridgeTCPConn(conn)
		}
	}()

	return ln, nil
}

func (s *Session) bridgeTCPConn(conn net.Conn) {
	s.bridgeTCPConnToTarget(conn, "adb", int(s.adbPort.Load()))
}

func (s *Session) bridgeTCPConnToTarget(conn net.Conn, target string, port int) {
	id := s.nextStreamID.Add(1)
	st := &tcpStream{
		id:     id,
		conn:   conn,
		openCh: make(chan error, 1),
	}
	s.streamsMu.Lock()
	s.streams[id] = st
	s.streamsMu.Unlock()

	openFrame, err := protocol.NewJSONFrame(protocol.FrameTCPOpen, id, protocol.TCPOpenPayload{
		Target: target,
		Port:   port,
	})
	if err != nil {
		s.closeStream(id, false)
		return
	}
	if err := s.SendFrame(openFrame); err != nil {
		s.closeStream(id, false)
		return
	}

	select {
	case err := <-st.openCh:
		if err != nil {
			fmt.Printf("[airdraft] phone refused ADB stream: %v\n", err)
			s.closeStream(id, false)
			return
		}
	case <-time.After(10 * time.Second):
		s.closeStream(id, true)
		return
	case <-s.closedCh:
		s.closeStream(id, false)
		return
	}

	buf := make([]byte, 32*1024)
	for {
		n, err := conn.Read(buf)
		if n > 0 {
			chunk := make([]byte, n)
			copy(chunk, buf[:n])
			if sendErr := s.SendFrame(protocol.Frame{
				Type:     protocol.FrameTCPData,
				StreamID: id,
				Payload:  chunk,
			}); sendErr != nil {
				break
			}
		}
		if err != nil {
			break
		}
	}
	s.closeStream(id, true)
}

// PushAPK streams an APK file over the encrypted tunnel to the companion app for instant install.
func (s *Session) PushAPK(ctx context.Context, apkPath, appName, version, note string) error {
	f, err := os.Open(apkPath)
	if err != nil {
		return err
	}
	defer f.Close()

	info, err := f.Stat()
	if err != nil {
		return err
	}
	totalSize := info.Size()

	// Compute SHA-256 checksum first for integrity verification on device.
	hasher := sha256.New()
	if _, err := io.Copy(hasher, f); err != nil {
		return err
	}
	checksum := hex.EncodeToString(hasher.Sum(nil))
	if _, err := f.Seek(0, io.SeekStart); err != nil {
		return err
	}

	if appName == "" {
		appName = strings.TrimSuffix(filepath.Base(apkPath), filepath.Ext(apkPath))
	}

	streamID := s.nextStreamID.Add(1)
	startFrame, err := protocol.NewJSONFrame(protocol.FramePushStart, streamID, protocol.PushStartPayload{
		AppName:     appName,
		FileName:    filepath.Base(apkPath),
		Version:     version,
		Size:        totalSize,
		SHA256:      checksum,
		ReleaseNote: note,
	})
	if err != nil {
		return err
	}
	if err := s.SendFrame(startFrame); err != nil {
		return err
	}

	buf := make([]byte, 64*1024)
	var sent int64
	startedAt := time.Now()

	for {
		select {
		case <-ctx.Done():
			return ctx.Err()
		default:
		}

		n, readErr := f.Read(buf)
		if n > 0 {
			chunk := make([]byte, n)
			copy(chunk, buf[:n])
			if err := s.SendFrame(protocol.Frame{
				Type:     protocol.FramePushChunk,
				StreamID: streamID,
				Payload:  chunk,
			}); err != nil {
				return err
			}
			sent += int64(n)
			pct := float64(sent) / float64(totalSize) * 100
			mbps := float64(sent) / (1024 * 1024) / maxFloat(time.Since(startedAt).Seconds(), 0.01)
			fmt.Printf("\r  Sending %-24s  %5.1f%%  (%.1f / %.1f MB • %.1f MB/s)",
				filepath.Base(apkPath), pct, float64(sent)/(1024*1024), float64(totalSize)/(1024*1024), mbps)
		}
		if readErr == io.EOF {
			break
		}
		if readErr != nil {
			return readErr
		}
	}
	fmt.Println()

	// Wait for phone checksum verification & installer trigger ack.
	timeout := time.NewTimer(25 * time.Second)
	defer timeout.Stop()
	for {
		select {
		case ack := <-s.pushAckCh:
			switch ack.Status {
			case "verifying":
				fmt.Println("  Phone verifying SHA-256 integrity...")
			case "ready", "installing":
				fmt.Println("  Build received & verified! Installer opened on phone.")
				return nil
			case "error":
				return fmt.Errorf("device rejected build: %s", ack.Error)
			}
		case <-timeout.C:
			return errors.New("timed out waiting for device verification ack")
		case <-s.closedCh:
			return errors.New("connection lost during verification")
		case <-ctx.Done():
			return ctx.Err()
		}
	}
}

func maxFloat(a, b float64) float64 {
	if a > b {
		return a
	}
	return b
}
