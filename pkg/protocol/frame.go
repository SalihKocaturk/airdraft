package protocol

import (
	"encoding/binary"
	"encoding/json"
	"errors"
)

// FrameType identifies the purpose of an Airdraft multiplexed frame.
type FrameType uint8

const (
	FrameHello         FrameType = 0x01
	FramePing          FrameType = 0x02
	FramePong          FrameType = 0x03
	FrameTCPOpen       FrameType = 0x10
	FrameTCPOpenOK     FrameType = 0x11
	FrameTCPData       FrameType = 0x12
	FrameTCPClose      FrameType = 0x13
	FramePushStart     FrameType = 0x20
	FramePushChunk     FrameType = 0x21
	FramePushAck       FrameType = 0x22
	FrameADBPortUpdate FrameType = 0x30
	FrameADBPairReq    FrameType = 0x31
	FrameADBPairResult FrameType = 0x32
)

const HeaderSize = 5

// Frame represents one binary-framed message inside the encrypted tunnel.
// Wire format: [1B FrameType][4B StreamID big-endian][Payload...]
type Frame struct {
	Type     FrameType
	StreamID uint32
	Payload  []byte
}

func (f Frame) Marshal() []byte {
	buf := make([]byte, HeaderSize+len(f.Payload))
	buf[0] = byte(f.Type)
	binary.BigEndian.PutUint32(buf[1:5], f.StreamID)
	copy(buf[5:], f.Payload)
	return buf
}

func UnmarshalFrame(data []byte) (Frame, error) {
	if len(data) < HeaderSize {
		return Frame{}, errors.New("frame shorter than header")
	}
	payload := make([]byte, len(data)-HeaderSize)
	copy(payload, data[HeaderSize:])
	return Frame{
		Type:     FrameType(data[0]),
		StreamID: binary.BigEndian.Uint32(data[1:5]),
		Payload:  payload,
	}, nil
}

// NewJSONFrame encodes a JSON control payload into a Frame.
func NewJSONFrame(frameType FrameType, streamID uint32, v any) (Frame, error) {
	raw, err := json.Marshal(v)
	if err != nil {
		return Frame{}, err
	}
	return Frame{
		Type:     frameType,
		StreamID: streamID,
		Payload:  raw,
	}, nil
}

// HelloPayload is exchanged immediately after two peers connect.
type HelloPayload struct {
	Role           string   `json:"role"` // "host" or "device"
	DeviceName     string   `json:"deviceName"`
	Platform       string   `json:"platform"` // "darwin", "linux", "windows", "android"
	AndroidVersion string   `json:"androidVersion,omitempty"`
	ADBPort        int      `json:"adbPort,omitempty"`
	LANIP          string   `json:"lanIp,omitempty"`
	LANPort        int      `json:"lanPort,omitempty"`
	Capabilities   []string `json:"capabilities"` // ["adb", "push"]
}

// TCPOpenPayload requests opening a TCP stream on the Android device (usually to Wireless ADB).
type TCPOpenPayload struct {
	Target string `json:"target"`         // "adb" or "custom"
	Port   int    `json:"port,omitempty"` // optional override port
}

// PushStartPayload initiates an APK build push to the companion app.
type PushStartPayload struct {
	AppName     string `json:"appName"`
	FileName    string `json:"fileName"`
	Version     string `json:"version,omitempty"`
	Size        int64  `json:"size"`
	SHA256      string `json:"sha256"`
	ReleaseNote string `json:"releaseNote,omitempty"`
}

// PushAckPayload reports build reception/verification/install status back to CLI.
type PushAckPayload struct {
	ReceivedBytes int64  `json:"receivedBytes"`
	Status        string `json:"status"` // "receiving", "verifying", "ready", "installing", "error"
	Error         string `json:"error,omitempty"`
}

// ADBPortUpdatePayload is pushed by Android whenever NsdManager detects a Wireless ADB port change.
type ADBPortUpdatePayload struct {
	Port  int    `json:"port"`
	LANIP string `json:"lanIp,omitempty"`
}

// ADBPairRequestPayload is sent by Android when the user enters the 6-digit Wireless Debugging
// pairing code into Airdraft's notification; the CLI tunnels `adb pair` automatically.
type ADBPairRequestPayload struct {
	PairPort int    `json:"pairPort"`
	Code     string `json:"code"`
}

// ADBPairResultPayload reports the outcome of automatic `adb pair` back to the Android app.
type ADBPairResultPayload struct {
	OK      bool   `json:"ok"`
	Message string `json:"message"`
}

// PairingURI is the payload embedded in the QR code displayed by `airdraft pair`.
type PairingURI struct {
	Version int    `json:"v"`
	Room    string `json:"r"`
	Key     string `json:"k"`
	Relay   string `json:"u"`
	Host    string `json:"h"`
	LANAddr string `json:"l,omitempty"`
}

// RelayEvent is a plaintext JSON text frame sent by the relay server for room lifecycle notifications.
type RelayEvent struct {
	Type    string `json:"type"` // "waiting", "peer_joined", "peer_left", "error"
	Message string `json:"message,omitempty"`
}
