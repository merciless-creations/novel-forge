# Disposable Linux image for the end-to-end installer test.
#
# systemd runs as PID 1 because setup.sh registers user services with
# `systemctl --user`, and a container without a user session cannot exercise
# that step at all. The image installs nothing Novel Forge installs for
# itself: setup.sh is expected to fetch its own dependencies.
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

# The package lists are deliberately left in place. setup.sh installs its own
# dependencies without refreshing them first, which is correct on a real
# machine and would fail here against the empty cache a cleanup leaves behind.
RUN apt-get update \
    && apt-get install --yes --no-install-recommends \
        systemd systemd-sysv dbus dbus-user-session \
        sudo ca-certificates curl

# OpenCode is a preflight requirement rather than something setup.sh installs,
# so the image supplies it. Pinned and checksummed for the same reason the
# installer pins what it fetches: an upstream release must not silently change
# what this test exercised.
ARG OPENCODE_VERSION=2.4.5
ARG OPENCODE_SHA256=51a439e5522d4dd05c2ac8e97cf3cfddeffdc3d4116f644acb901741d940fdff
RUN set -eux; \
    url="https://github.com/anomalyco/opencode/releases/download/v${OPENCODE_VERSION}/opencode-linux-x64.tar.gz"; \
    curl --fail --location --silent --show-error --output /tmp/opencode.tar.gz "$url"; \
    echo "${OPENCODE_SHA256}  /tmp/opencode.tar.gz" | sha256sum --check --strict; \
    tar -xzf /tmp/opencode.tar.gz -C /usr/local/bin opencode; \
    rm -f /tmp/opencode.tar.gz; \
    chmod 0755 /usr/local/bin/opencode

RUN useradd --create-home --shell /bin/bash novelist \
    && printf 'novelist ALL=(ALL) NOPASSWD:ALL\n' > /etc/sudoers.d/novelist \
    && chmod 0440 /etc/sudoers.d/novelist

# Login shells read this, and setup.sh appends nothing to it any more. Its
# presence keeps the shell-configuration cleanup path exercised rather than
# skipped for want of a file.
RUN touch /home/novelist/.bashrc && chown novelist:novelist /home/novelist/.bashrc

STOPSIGNAL SIGRTMIN+3
CMD ["/lib/systemd/systemd"]
