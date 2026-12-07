package protocol

import (
	"bytes"
	"encoding/json"
	"testing"
)

func TestFrameMarshalUnmarshal(t *testing.T) {
	orig := Frame{
		Type:     FrameTCPData,
		StreamID: 42,
		Payload:  []byte("adb-packet-bytes"),
	}
	raw := orig.Marshal()
	parsed, err := UnmarshalFrame(raw)
	if err != nil {
		t.Fatalf("UnmarshalFrame failed: %v", err)
	}
	if parsed.Type != orig.Type || parsed.StreamID != orig.StreamID || !bytes.Equal(parsed.Payload, orig.Payload) {
		t.Fatalf("mismatch: got %+v, want %+v", parsed, orig)
	}
}

func TestJSONFrame(t *testing.T) {
	f, err := NewJSONFrame(FrameHello, 0, HelloPayload{
		Role:         "device",
		DeviceName:   "Pixel 9 Pro",
		Platform:     "android",
		ADBPort:      38421,
		Capabilities: []string{"adb", "push"},
	})
	if err != nil {
		t.Fatalf("NewJSONFrame failed: %v", err)
	}
	var out HelloPayload
	if err := json.Unmarshal(f.Payload, &out); err != nil {
		t.Fatalf("unmarshal payload: %v", err)
	}
	if out.ADBPort != 38421 || out.DeviceName != "Pixel 9 Pro" {
		t.Fatalf("unexpected payload: %+v", out)
	}
}
