# Disposable image for the OS-level write-prevention verification battery
# (enforce-canon-os-boundary Task 7.12).
#
# Deliberately not the end-to-end installer image one directory up: that one
# runs systemd as PID 1 and needs --privileged --cgroupns=host because it
# drives real systemd user units. This battery needs none of that — only a
# throwaway OS account, real POSIX ACLs, git, and an interpreter — so it
# stays a plain, fast container instead of inheriting the heavier image.
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install --yes --no-install-recommends \
        acl sudo git python3 nodejs ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# A real, unprivileged, sudo-capable account: the harness creates and
# removes its own throwaway agent account as root via sudo, exactly as it
# would on a bare disposable CI runner, so this image changes nothing about
# what the harness itself does or proves.
RUN useradd --create-home --shell /bin/bash author \
    && printf 'author ALL=(ALL) NOPASSWD:ALL\n' > /etc/sudoers.d/author \
    && chmod 0440 /etc/sudoers.d/author
