package crypto

import (
	"bytes"
	"testing"
)

func TestSealAndOpenRoundTrip(t *testing.T) {
	key, err := GenerateKey()
	if err != nil {
		t.Fatalf("GenerateKey failed: %v", err)
	}

	encoded := EncodeKey(key)
	decoded, err := DecodeKey(encoded)
	if err != nil {
		t.Fatalf("DecodeKey failed: %v", err)
	}
	if !bytes.Equal(key, decoded) {
		t.Fatalf("key mismatch after base64 round trip")
	}

	c, err := NewCipher(decoded)
	if err != nil {
		t.Fatalf("NewCipher failed: %v", err)
	}

	msg := []byte("hello airdraft wireless adb tunnel!")
	sealed, err := c.Seal(msg)
	if err != nil {
		t.Fatalf("Seal failed: %v", err)
	}

	opened, err := c.Open(sealed)
	if err != nil {
		t.Fatalf("Open failed: %v", err)
	}
	if !bytes.Equal(msg, opened) {
		t.Fatalf("got %q, want %q", opened, msg)
	}

	// Tampering must fail authentication
	sealed[len(sealed)-1] ^= 0xFF
	if _, err := c.Open(sealed); err == nil {
		t.Fatalf("expected error on tampered ciphertext")
	}
}
