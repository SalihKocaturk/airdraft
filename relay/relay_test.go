package main

import (
	"bytes"
	"encoding/json"
	"net/http/httptest"
	"strings"
	"testing"

	"airdraft/pkg/crypto"
	"airdraft/pkg/protocol"
	"github.com/gorilla/websocket"
)

func TestRelayEndToEndEncryptedForwarding(t *testing.T) {
	relay := NewRelayServer()
	ts := httptest.NewServer(relay.Handler())
	defer ts.Close()

	wsURL := "ws" + strings.TrimPrefix(ts.URL, "http") + "/v1/room/0123456789abcdef0123456789abcdef"

	hostConn, _, err := websocket.DefaultDialer.Dial(wsURL+"?role=host", nil)
	if err != nil {
		t.Fatalf("host dial failed: %v", err)
	}
	defer hostConn.Close()

	// Host should receive "waiting"
	_, evBytes, err := hostConn.ReadMessage()
	if err != nil {
		t.Fatalf("host read waiting event: %v", err)
	}
	var ev protocol.RelayEvent
	if err := json.Unmarshal(evBytes, &ev); err != nil || ev.Type != "waiting" {
		t.Fatalf("expected waiting event, got %s (%v)", evBytes, err)
	}

	// Device joins
	devConn, _, err := websocket.DefaultDialer.Dial(wsURL+"?role=device", nil)
	if err != nil {
		t.Fatalf("device dial failed: %v", err)
	}
	defer devConn.Close()

	// Both receive peer_joined
	_, hJoin, _ := hostConn.ReadMessage()
	_, dJoin, _ := devConn.ReadMessage()
	if !strings.Contains(string(hJoin), "peer_joined") || !strings.Contains(string(dJoin), "peer_joined") {
		t.Fatalf("expected peer_joined events, got host=%s dev=%s", hJoin, dJoin)
	}

	// Exchange an E2EE encrypted protocol frame
	key, _ := crypto.GenerateKey()
	c, _ := crypto.NewCipher(key)

	frame := protocol.Frame{
		Type:     protocol.FrameTCPData,
		StreamID: 7,
		Payload:  []byte("CNXN\x00\x00\x00\x01host::airdraft"),
	}
	sealed, err := c.Seal(frame.Marshal())
	if err != nil {
		t.Fatalf("seal failed: %v", err)
	}

	if err := hostConn.WriteMessage(websocket.BinaryMessage, sealed); err != nil {
		t.Fatalf("host write failed: %v", err)
	}

	msgType, gotSealed, err := devConn.ReadMessage()
	if err != nil {
		t.Fatalf("device read failed: %v", err)
	}
	if msgType != websocket.BinaryMessage {
		t.Fatalf("expected binary message, got %d", msgType)
	}

	plain, err := c.Open(gotSealed)
	if err != nil {
		t.Fatalf("device decrypt failed: %v", err)
	}
	gotFrame, err := protocol.UnmarshalFrame(plain)
	if err != nil {
		t.Fatalf("unmarshal frame failed: %v", err)
	}
	if gotFrame.StreamID != 7 || !bytes.Equal(gotFrame.Payload, frame.Payload) {
		t.Fatalf("unexpected decrypted frame: %+v", gotFrame)
	}
}
