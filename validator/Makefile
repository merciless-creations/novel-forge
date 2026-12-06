BINARY := novel-forge-validator
VERSION ?= dev
DIST := dist
TARGETS := linux/amd64 linux/arm64 darwin/amd64 darwin/arm64
LDFLAGS := -s -w -X github.com/merciless-creations/novel-forge/validator/internal/version.Build=$(VERSION)

.PHONY: build test clean

build: clean
	@mkdir -p $(DIST)
	@set -eu; for target in $(TARGETS); do \
		os=$${target%/*}; arch=$${target#*/}; \
		output="$(DIST)/$(BINARY)-$(VERSION)-$${os}-$${arch}"; \
		CGO_ENABLED=0 GOOS=$$os GOARCH=$$arch go build -trimpath -ldflags='$(LDFLAGS)' -o "$$output" ./cmd/novel-forge-validator; \
	done

test:
	@GOPROXY=off GOSUMDB=off go test -race -shuffle=on -count=1 ./...

clean:
	@rm -rf $(DIST)
