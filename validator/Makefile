BINARY := novel-forge-validator
VERSION ?= dev
DIST := dist
TARGETS := linux/amd64 linux/arm64 darwin/amd64 darwin/arm64
LDFLAGS := -s -w -X github.com/merciless-creations/novel-forge/validator/internal/version.Build=$(VERSION)

.PHONY: build checksums test clean

# Emits the pins.env lines describing the artefacts in $(DIST). The installer
# verifies a downloaded binary against these, so they are generated from a real
# build rather than written by hand: the hand-written set went stale the first
# time a rule changed and would have failed every install.
checksums:
	@set -eu; for file in $(DIST)/$(BINARY)-$(VERSION)-*; do \
		target="$${file##*-$(VERSION)-}"; \
		name="$$(printf '%s' "$$target" | tr 'a-z-' 'A-Z_')"; \
		sum="$$(shasum -a 256 "$$file" 2>/dev/null || sha256sum "$$file")"; \
		printf 'NF_VALIDATOR_SHA256_%s=%s\n' "$$name" "$${sum%% *}"; \
	done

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
