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

# -buildvcs=false is load-bearing, not tidiness. Go otherwise stamps
# vcs.revision, vcs.time and vcs.modified into the binary, which makes the
# checksums in pins.env unsatisfiable by construction: regenerating them dirties
# the tree, and committing them moves the revision, so the pins can never
# describe the commit that carries them. Every commit, even one touching only
# the README, would invalidate all four. The release artefact is identified by
# -X version.Build and by the tag the release workflow refuses to disagree with.
build: clean
	@mkdir -p $(DIST)
	@set -eu; for target in $(TARGETS); do \
		os=$${target%/*}; arch=$${target#*/}; \
		output="$(DIST)/$(BINARY)-$(VERSION)-$${os}-$${arch}"; \
		CGO_ENABLED=0 GOOS=$$os GOARCH=$$arch go build -trimpath -buildvcs=false -ldflags='$(LDFLAGS)' -o "$$output" ./cmd/novel-forge-validator; \
	done

test:
	@GOPROXY=off GOSUMDB=off go test -race -shuffle=on -count=1 ./...

clean:
	@rm -rf $(DIST)
