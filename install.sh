#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MPV_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/mpv"
SCRIPTS_DIR="$MPV_CONFIG_DIR/scripts"
OPTS_DIR="$MPV_CONFIG_DIR/script-opts"

mkdir -p "$SCRIPTS_DIR" "$OPTS_DIR"

rm -rf "$SCRIPTS_DIR/dango"
cp -R "$REPO_DIR/scripts/dango" "$SCRIPTS_DIR/dango"

if [ ! -f "$OPTS_DIR/dango.conf" ]; then
    cp "$REPO_DIR/script-opts/dango.conf.example" "$OPTS_DIR/dango.conf"
    echo "Created $OPTS_DIR/dango.conf — edit server_url and api_key."
else
    echo "Kept existing $OPTS_DIR/dango.conf"
fi

echo "Installed mpv-dango to $SCRIPTS_DIR/dango"
