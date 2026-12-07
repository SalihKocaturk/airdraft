package main

import (
	"context"
	"encoding/json"
	"flag"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"sync"
	"syscall"
	"time"

	"airdraft/pkg/protocol"
	"github.com/gorilla/websocket"
)

const (
	writeWait          = 15 * time.Second
	pongWait           = 45 * time.Second
	pingPeriod         = 20 * time.Second
	waitingPeerTimeout = 5 * time.Minute
	maxMessageSize     = 2 * 1024 * 1024 // 2 MiB per binary frame
	maxRooms           = 5000
	maxConnsPerIP      = 24
	minTokenLength     = 16
)

var upgrader = websocket.Upgrader{
	ReadBufferSize:  64 * 1024,
	WriteBufferSize: 64 * 1024,
	// Reject browser cross-site WebSocket hijacking (native CLI & Android clients send no Origin header).
	CheckOrigin: func(r *http.Request) bool {
		return r.Header.Get("Origin") == ""
	},
}

type peer struct {
	role string
	conn *websocket.Conn
	mu   sync.Mutex
}

func (p *peer) writeMessage(msgType int, data []byte) error {
	p.mu.Lock()
	defer p.mu.Unlock()
	_ = p.conn.SetWriteDeadline(time.Now().Add(writeWait))
	return p.conn.WriteMessage(msgType, data)
}

func (p *peer) sendEvent(ev protocol.RelayEvent) {
	raw, err := json.Marshal(ev)
	if err != nil {
		return
	}
	_ = p.writeMessage(websocket.TextMessage, raw)
}

type room struct {
	mu     sync.Mutex
	host   *peer
	device *peer
}

func (r *room) other(role string) *peer {
	r.mu.Lock()
	defer r.mu.Unlock()
	if role == "host" {
		return r.device
	}
	return r.host
}

type RelayServer struct {
	mu      sync.RWMutex
	rooms   map[string]*room
	ipConns map[string]int
}

func NewRelayServer() *RelayServer {
	return &RelayServer{
		rooms:   make(map[string]*room),
		ipConns: make(map[string]int),
	}
}

func (s *RelayServer) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/healthz", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"ok":true,"service":"airdraft-relay"}`))
	})
	mux.HandleFunc("/v1/room/", s.handleRoom)
	return mux
}

func clientIP(r *http.Request) string {
	if xff := r.Header.Get("X-Forwarded-For"); xff != "" {
		parts := strings.Split(xff, ",")
		if ip := strings.TrimSpace(parts[0]); ip != "" {
			return ip
		}
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

func (s *RelayServer) acquireIPSlot(ip string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.ipConns[ip] >= maxConnsPerIP {
		return false
	}
	s.ipConns[ip]++
	return true
}

func (s *RelayServer) releaseIPSlot(ip string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.ipConns[ip] <= 1 {
		delete(s.ipConns, ip)
	} else {
		s.ipConns[ip]--
	}
}

func (s *RelayServer) getOrCreateRoom(token string) (*room, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if rm, ok := s.rooms[token]; ok {
		return rm, true
	}
	if len(s.rooms) >= maxRooms {
		return nil, false
	}
	rm := &room{}
	s.rooms[token] = rm
	return rm, true
}

func (s *RelayServer) cleanupRoomIfEmpty(token string, rm *room) {
	s.mu.Lock()
	defer s.mu.Unlock()
	rm.mu.Lock()
	empty := rm.host == nil && rm.device == nil
	rm.mu.Unlock()
	if empty {
		delete(s.rooms, token)
	}
}

func (s *RelayServer) handleRoom(w http.ResponseWriter, r *http.Request) {
	token := strings.TrimSpace(strings.TrimPrefix(r.URL.Path, "/v1/room/"))
	role := r.URL.Query().Get("role")
	if len(token) < minTokenLength || len(token) > 128 || (role != "host" && role != "device") {
		http.Error(w, "invalid room token or role", http.StatusBadRequest)
		return
	}

	ip := clientIP(r)
	if !s.acquireIPSlot(ip) {
		http.Error(w, "too many active connections", http.StatusTooManyRequests)
		return
	}

	rm, ok := s.getOrCreateRoom(token)
	if !ok {
		s.releaseIPSlot(ip)
		http.Error(w, "relay capacity reached", http.StatusServiceUnavailable)
		return
	}

	conn, err := upgrader.Upgrade(w, r, nil)
	if err != nil {
		s.releaseIPSlot(ip)
		s.cleanupRoomIfEmpty(token, rm)
		return
	}

	conn.SetReadLimit(maxMessageSize)
	_ = conn.SetReadDeadline(time.Now().Add(pongWait))
	conn.SetPongHandler(func(string) error {
		return conn.SetReadDeadline(time.Now().Add(pongWait))
	})

	p := &peer{role: role, conn: conn}

	var other *peer
	rm.mu.Lock()
	if role == "host" {
		if rm.host != nil {
			_ = rm.host.conn.Close()
		}
		rm.host = p
		other = rm.device
	} else {
		if rm.device != nil {
			_ = rm.device.conn.Close()
		}
		rm.device = p
		other = rm.host
	}
	rm.mu.Unlock()

	if other != nil {
		p.sendEvent(protocol.RelayEvent{Type: "peer_joined", Message: "connected to peer"})
		other.sendEvent(protocol.RelayEvent{Type: "peer_joined", Message: "peer connected"})
	} else {
		p.sendEvent(protocol.RelayEvent{Type: "waiting", Message: "waiting for peer"})
	}

	done := make(chan struct{})
	// Keepalive pinger & lonely-room expiry watchdog.
	go func() {
		pingTicker := time.NewTicker(pingPeriod)
		lonelyTimer := time.NewTimer(waitingPeerTimeout)
		defer pingTicker.Stop()
		defer lonelyTimer.Stop()
		for {
			select {
			case <-pingTicker.C:
				if err := p.writeMessage(websocket.PingMessage, nil); err != nil {
					return
				}
			case <-lonelyTimer.C:
				if rm.other(role) == nil {
					_ = conn.Close()
					return
				}
			case <-done:
				return
			}
		}
	}()

	defer func() {
		close(done)
		_ = conn.Close()
		s.releaseIPSlot(ip)

		var remaining *peer
		rm.mu.Lock()
		if role == "host" && rm.host == p {
			rm.host = nil
			remaining = rm.device
		} else if role == "device" && rm.device == p {
			rm.device = nil
			remaining = rm.host
		}
		rm.mu.Unlock()

		if remaining != nil {
			remaining.sendEvent(protocol.RelayEvent{Type: "peer_left", Message: "peer disconnected"})
		}
		s.cleanupRoomIfEmpty(token, rm)
	}()

	for {
		msgType, data, err := conn.ReadMessage()
		if err != nil {
			break
		}
		if msgType != websocket.BinaryMessage {
			continue
		}
		target := rm.other(role)
		if target == nil {
			continue
		}
		if err := target.writeMessage(websocket.BinaryMessage, data); err != nil {
			break
		}
	}
}

func main() {
	defaultAddr := ":8443"
	if envPort := os.Getenv("PORT"); envPort != "" {
		defaultAddr = ":" + envPort
	}
	addr := flag.String("addr", defaultAddr, "listen address for airdraft-relay")
	flag.Parse()

	relay := NewRelayServer()
	srv := &http.Server{
		Addr:              *addr,
		Handler:           relay.Handler(),
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	go func() {
		log.Printf("airdraft-relay listening on %s (hardened zero-knowledge E2EE mode)", *addr)
		if err := srv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			log.Fatalf("listen error: %v", err)
		}
	}()

	stop := make(chan os.Signal, 1)
	signal.Notify(stop, syscall.SIGINT, syscall.SIGTERM)
	<-stop

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_ = srv.Shutdown(ctx)
	log.Println("airdraft-relay shut down cleanly")
}
