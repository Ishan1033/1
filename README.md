# spotty

A Bash TTY client for Spotify, built as a project for bashed.hackclub.com.

## Project setup

Open this folder in a Bash-compatible terminal (Git Bash or WSL on Windows).

1. Install the command-line dependencies: `curl`, `jq`, `fzf`, `openssl`, and Python 3.
2. Run `./spotty.sh check` to verify them.
3. Run `./spotty.sh setup`. This creates a private `.env` file.
4. In the [Spotify Developer Dashboard](https://developer.spotify.com/dashboard), create an app, copy its Client ID into `.env`, and add `http://127.0.0.1:8888/callback` as its redirect URI.

## What works

- `auth` — Browser-based Spotify OAuth login using PKCE; tokens are stored locally.
- `search <words>` — Search up to ten Spotify tracks.
- `devices` — List Spotify Connect devices available to the user.
- `play <spotify:track:...>` — Send a track to the active Spotify device.

Spotify requires the owner of a Development Mode app to have an active Premium subscription for Web API requests. Playback also requires Premium and an active Spotify device.

## Commands so far

```bash
./spotty.sh check
./spotty.sh setup
./spotty.sh auth
./spotty.sh search "Daft Punk"
./spotty.sh devices
./spotty.sh play "spotify:track:0VjIjW4GlUZAMYd2vXMi3b"
```

## Safety

`.env` and saved tokens are excluded from Git. Do not share or commit them.
