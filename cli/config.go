package main

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"time"
)

type PairedDevice struct {
	ID             string    `json:"id"`
	Name           string    `json:"name"`
	RoomCode       string    `json:"roomCode"`
	Key            string    `json:"key"` // base64url 32-byte AES-256-GCM key
	RelayURL       string    `json:"relayUrl"`
	LastLANIP      string    `json:"lastLanIp,omitempty"`
	LastLANPort    int       `json:"lastLanPort,omitempty"`
	AndroidVersion string    `json:"androidVersion,omitempty"`
	PairedAt       time.Time `json:"pairedAt"`
}

type ConfigStore struct {
	DefaultDevice string         `json:"defaultDevice,omitempty"`
	Devices       []PairedDevice `json:"devices"`
}

func configPath() (string, error) {
	dir, err := os.UserConfigDir()
	if err != nil {
		home, herr := os.UserHomeDir()
		if herr != nil {
			return "", herr
		}
		dir = filepath.Join(home, ".config")
	}
	return filepath.Join(dir, "airdraft", "devices.json"), nil
}

func LoadConfig() (*ConfigStore, error) {
	path, err := configPath()
	if err != nil {
		return nil, err
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return &ConfigStore{}, nil
		}
		return nil, err
	}
	var cfg ConfigStore
	if err := json.Unmarshal(raw, &cfg); err != nil {
		return nil, err
	}
	return &cfg, nil
}

func SaveConfig(cfg *ConfigStore) error {
	path, err := configPath()
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	raw, err := json.MarshalIndent(cfg, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(path, raw, 0o600)
}

func (c *ConfigStore) UpsertDevice(dev PairedDevice) {
	for i := range c.Devices {
		if c.Devices[i].RoomCode == dev.RoomCode || c.Devices[i].ID == dev.ID {
			c.Devices[i] = dev
			c.DefaultDevice = dev.ID
			return
		}
	}
	c.Devices = append(c.Devices, dev)
	c.DefaultDevice = dev.ID
}

func (c *ConfigStore) FindDevice(query string) (*PairedDevice, error) {
	if len(c.Devices) == 0 {
		return nil, errors.New("no paired devices found — run `airdraft pair` first")
	}
	if query == "" {
		for i := range c.Devices {
			if c.Devices[i].ID == c.DefaultDevice {
				return &c.Devices[i], nil
			}
		}
		return &c.Devices[0], nil
	}
	for i := range c.Devices {
		if c.Devices[i].ID == query || c.Devices[i].Name == query || c.Devices[i].RoomCode == query {
			return &c.Devices[i], nil
		}
	}
	return nil, errors.New("device not found: " + query)
}
