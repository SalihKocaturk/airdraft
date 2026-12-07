package crypto

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
)

const (
	KeySize   = 32
	NonceSize = 12
)

// Cipher wraps AES-256-GCM authenticated encryption for end-to-end encrypted Airdraft frames.
// Identical primitive is natively hardware-accelerated on Android via javax.crypto (AES/GCM/NoPadding).
type Cipher struct {
	aead cipher.AEAD
}

// NewCipher creates an AES-256-GCM cipher from a 32-byte key.
func NewCipher(key []byte) (*Cipher, error) {
	if len(key) != KeySize {
		return nil, fmt.Errorf("invalid key size: got %d, want %d", len(key), KeySize)
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	aead, err := cipher.NewGCM(block)
	if err != nil {
		return nil, err
	}
	return &Cipher{aead: aead}, nil
}

// GenerateKey generates a cryptographically secure 32-byte random key.
func GenerateKey() ([]byte, error) {
	key := make([]byte, KeySize)
	if _, err := io.ReadFull(rand.Reader, key); err != nil {
		return nil, err
	}
	return key, nil
}

// EncodeKey encodes a 32-byte key as URL-safe unpadded base64.
func EncodeKey(key []byte) string {
	return base64.RawURLEncoding.EncodeToString(key)
}

// DecodeKey decodes a URL-safe base64 key string.
func DecodeKey(encoded string) ([]byte, error) {
	key, err := base64.RawURLEncoding.DecodeString(encoded)
	if err != nil {
		return nil, err
	}
	if len(key) != KeySize {
		return nil, fmt.Errorf("decoded key length %d != %d", len(key), KeySize)
	}
	return key, nil
}

// DeriveKeyFromCode deterministically derives a 32-byte key from a room code and PIN
// for manual pairing fallback when QR scanning is unavailable.
func DeriveKeyFromCode(roomCode, pin string) []byte {
	h := sha256.Sum256([]byte("airdraft:v1:key:" + roomCode + ":" + pin))
	return h[:]
}

// RoomToken binds the room URL token to BOTH the room code and the 256-bit E2EE secret key.
// Without the 256-bit secret, an attacker cannot guess, enumerate, or hijack an active room.
func RoomToken(roomCode, encodedKey string) string {
	h := sha256.Sum256([]byte("airdraft:v1:room:" + roomCode + ":" + encodedKey))
	return hex.EncodeToString(h[:])
}

// Seal encrypts plaintext and returns [12-byte nonce][ciphertext + 16-byte tag].
func (c *Cipher) Seal(plaintext []byte) ([]byte, error) {
	nonce := make([]byte, NonceSize)
	if _, err := io.ReadFull(rand.Reader, nonce); err != nil {
		return nil, err
	}
	out := make([]byte, NonceSize, NonceSize+len(plaintext)+c.aead.Overhead())
	copy(out, nonce)
	return c.aead.Seal(out, nonce, plaintext, nil), nil
}

// Open decrypts [12-byte nonce][ciphertext + 16-byte tag] and verifies authenticity.
func (c *Cipher) Open(sealed []byte) ([]byte, error) {
	if len(sealed) < NonceSize+c.aead.Overhead() {
		return nil, errors.New("ciphertext too short")
	}
	nonce := sealed[:NonceSize]
	ciphertext := sealed[NonceSize:]
	return c.aead.Open(nil, nonce, ciphertext, nil)
}
