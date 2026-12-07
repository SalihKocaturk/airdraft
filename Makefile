.PHONY: cli relay test build-all clean

GO ?= /opt/homebrew/bin/go
FLUTTER ?= $(HOME)/FlutterDev/flutter/bin/flutter

cli:
	$(GO) build -o bin/airdraft ./cli

relay:
	$(GO) build -o bin/airdraft-relay ./relay

build-all: cli relay

test:
	$(GO) test -v ./...

run-relay:
	$(GO) run ./relay

app-apk:
	cd app && $(FLUTTER) build apk --debug

clean:
	rm -rf bin/
