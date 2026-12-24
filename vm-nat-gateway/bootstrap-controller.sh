#!/bin/bash
# Run as ubuntu on the controller. Private keys never leave this VM.
set -euo pipefail
umask 077
mkdir -p "$HOME/.ssh" "$HOME/.config/vm-nat"
if [ ! -f "$HOME/.ssh/id_ed25519" ]; then
  ssh-keygen -q -t ed25519 -N '' -f "$HOME/.ssh/id_ed25519" -C vm-nat-controller
fi
if [ ! -f "$HOME/.config/vm-nat/iam-private.pem" ]; then
  openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:4096 \
    -out "$HOME/.config/vm-nat/iam-private.pem"
fi
openssl pkey -in "$HOME/.config/vm-nat/iam-private.pem" -pubout \
  -out "$HOME/.config/vm-nat/iam-public.pem"
if [ ! -x "$HOME/.nebius/bin/nebius" ]; then
  curl -fsSL https://artifacts.nebius.cloud/cli/install.sh | NEBIUS_CLI_VERSION=0.12.294 bash
fi
