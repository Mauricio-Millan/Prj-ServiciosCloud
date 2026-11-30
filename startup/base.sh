#!/usr/bin/env bash
# Bastion: solo el Ops Agent
set -euo pipefail
if ! dpkg -s google-cloud-ops-agent >/dev/null 2>&1; then
  curl -sSfO https://dl.google.com/cloudagents/add-google-cloud-ops-agent-repo.sh
  bash add-google-cloud-ops-agent-repo.sh --also-install
fi
