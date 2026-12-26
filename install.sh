#!/usr/bin/env sh
set -eu

MPV_DANGO_REPO="${MPV_DANGO_REPO:-dango-service/mpv-dango}"
MPV_DANGO_REF="${MPV_DANGO_REF:-HEAD}"
MPV_DANGO_BASE_URL="${MPV_DANGO_BASE_URL:-https://raw.githubusercontent.com/${MPV_DANGO_REPO}/${MPV_DANGO_REF}}"
MPV_CONFIG_DIR="${MPV_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/mpv}"
SCRIPTS_DIR="$MPV_CONFIG_DIR/scripts"
OPTS_DIR="$MPV_CONFIG_DIR/script-opts"
CONF_PATH="$OPTS_DIR/dango.conf"

SCRIPT_DIR=""
if [ -n "${0:-}" ] && [ -f "$0" ]; then
    SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
fi

mkdir -p "$SCRIPTS_DIR" "$OPTS_DIR"

if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/scripts/dango/main.lua" ] && [ -f "$SCRIPT_DIR/script-opts/dango.conf.example" ]; then
    rm -rf "$SCRIPTS_DIR/dango"
    cp -R "$SCRIPT_DIR/scripts/dango" "$SCRIPTS_DIR/dango"
    if [ ! -f "$CONF_PATH" ]; then
        cp "$SCRIPT_DIR/script-opts/dango.conf.example" "$CONF_PATH"
        echo "Created $CONF_PATH - edit server_url and api_key."
    else
        echo "Kept existing $CONF_PATH"
    fi
else
    if ! command -v curl >/dev/null 2>&1; then
        echo "Error: curl is required to install mpv-dango." >&2
        exit 1
    fi

    TMP_DIR="$(mktemp -d)"
    trap 'rm -rf "$TMP_DIR"' EXIT INT TERM
    mkdir -p "$TMP_DIR/dango"

    echo "Downloading mpv-dango from $MPV_DANGO_BASE_URL ..."
    for file in main.lua dango_parser.lua dango_sidecar.lua dango_queue.lua; do
        curl -fsSL "$MPV_DANGO_BASE_URL/scripts/dango/$file" -o "$TMP_DIR/dango/$file"
    done

    CONF_TMP=""
    if [ ! -f "$CONF_PATH" ]; then
        CONF_TMP="$TMP_DIR/dango.conf"
        curl -fsSL "$MPV_DANGO_BASE_URL/script-opts/dango.conf.example" -o "$CONF_TMP"
    fi

    rm -rf "$SCRIPTS_DIR/dango"
    cp -R "$TMP_DIR/dango" "$SCRIPTS_DIR/dango"

    if [ -n "$CONF_TMP" ]; then
        cp "$CONF_TMP" "$CONF_PATH"
        echo "Created $CONF_PATH - edit server_url and api_key."
    else
        echo "Kept existing $CONF_PATH"
    fi
fi

echo "Installed mpv-dango to $SCRIPTS_DIR/dango"
