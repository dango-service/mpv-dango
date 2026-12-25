# mpv-dango

Local video scrobbler plugin for **mpv** that syncs anime, TV series, and movies to your **Dango** server (`POST /api/v1/scrobble`), following the same durable offline-queue and `dango.json` sidecar conventions as **Kodango**.

- No custom `mpv` fork or external Python daemon required — uses your existing `mpv` + `curl` asynchronously.
- Preserves a durable chronological offline queue (`dango_queue.json`) so Dango can apply per-tracker policies (latest progress for AniList/MAL, full episode watch history for Trakt/Simkl).
- Supports per-folder `dango.json` (and per-file `<video>.json`) sidecars with `identifiers`, `season`, `episode_offset`, and per-season overrides.

## Requirements

- `mpv` (any recent official/system build)
- `curl` available in `PATH` (preinstalled on Linux, macOS, and Windows 10/11)
- A running Dango instance with a Personal API Token (`dango_tok_...`)

## Installation

### Linux / macOS

```sh
curl -fsSL https://raw.githubusercontent.com/dango-service/mpv-dango/HEAD/install.sh | sh
```

Then edit `~/.config/mpv/script-opts/dango.conf` with your `server_url` and `api_key`.

### Windows (CMD)

```bat
powershell -ExecutionPolicy ByPass -c "irm https://raw.githubusercontent.com/dango-service/mpv-dango/HEAD/install.ps1 | iex"
```

### Windows (PowerShell)

```powershell
irm https://raw.githubusercontent.com/dango-service/mpv-dango/HEAD/install.ps1 | iex
```

Then edit `%APPDATA%\mpv\script-opts\dango.conf` with your `server_url` and `api_key`.

> Note: `mpv-dango` only uses `curl` (preinstalled on Linux, macOS, and Windows 10/11). No `ffmpeg` or external daemon is required.
> You can override the target directory with `MPV_CONFIG_DIR` or install a specific branch/tag with `MPV_DANGO_REF` (e.g. `v0.1.0` or `develop`).

### Local / Manual Install

1. Run `./install.sh` (Linux/macOS) or `.\install.ps1` (Windows) from a cloned checkout, **or**
2. Copy `scripts/dango/` into your mpv `scripts/` folder (`~/.config/mpv/scripts/dango` or `%APPDATA%\mpv\scripts\dango`).
3. Copy `script-opts/dango.conf.example` to `script-opts/dango.conf` and set `server_url` and `api_key`.

## Identifying Series & Movies (`dango.json`)

Place an optional `dango.json` in the media folder (or show root folder when using `Season X/` subfolders). See [`dango.example.json`](dango.example.json):

```json
{
  "title": "Frieren: Beyond Journey's End",
  "media_type": "anime",
  "season": 1,
  "identifiers": {
    "anilist_id": 154587,
    "tvdb_id": 424536
  }
}
```

You can also include catalog IDs directly in folder or file names, e.g. `Dandadan [anilist_id=171018]` or `Severance {tvdb-371980}`.

## Keybindings

| Shortcut | Action |
| :--- | :--- |
| `Ctrl+u` | Force scrobble current video immediately |
| `Ctrl+Alt+u` | Flush offline queue and retry any rejected items |
| `Alt+d` | Show detected title, IDs, and queue status on OSD |
| `Ctrl+Alt+t` | Test connection to Dango (`/api/v1/auth/me`) |

## Running Tests

```sh
luajit tests/test_parser.lua scripts/dango
luajit tests/test_queue.lua scripts/dango
luajit tests/test_sidecar.lua scripts/dango
```

Also compatible with Lua 5.4/5.5 (`lua tests/test_parser.lua scripts/dango`).
