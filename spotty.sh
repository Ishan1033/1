#!/usr/bin/env bash
# spotty — a terminal client for Spotify

set -euo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$PROJECT_DIR"

if [[ -f .env ]]; then
  # shellcheck disable=SC1091
  source .env
fi

usage() {
  cat <<'EOF'
Usage: ./spotty.sh <command>

Commands:
  check       Verify required command-line tools are installed
  setup       Explain how to configure your local Spotify credentials
  help        Show this message
  auth        Sign in to Spotify
  search <words>  Search Spotify tracks
  devices     List available Spotify playback devices
  play <uri>  Play a Spotify track URI on the active device

Coming soon: pause, resume, queue, and interactive search
EOF
}

check_dependencies() {
  local missing=0
  local command

  for command in curl jq fzf openssl python; do
    if command -v "$command" >/dev/null 2>&1; then
      printf '✓ %s\n' "$command"
    else
      printf '✗ %s (missing)\n' "$command"
      missing=1
    fi
  done

  if (( missing )); then
    printf '\nInstall the missing tools, then run: ./spotty.sh check\n' >&2
    return 1
  fi
}

setup() {
  if [[ -f .env ]]; then
    printf '.env already exists. Edit it to add SPOTIFY_CLIENT_ID.\n'
  else
    cp .env.example .env
    printf 'Created .env. Add your Spotify Client ID to it.\n'
  fi

  printf '%s\n' 'Dashboard: https://developer.spotify.com/dashboard'
  printf '%s\n' 'Set this Redirect URI in your app: http://127.0.0.1:8888/callback'
}

base64url() {
  openssl base64 -A | tr '+/' '-_' | tr -d '='
}

make_random_string() {
  openssl rand 64 | base64url
}

url_decode() {
  local encoded="${1//+/ }"
  printf '%b' "${encoded//%/\\x}"
}

get_query_parameter() {
  local url="$1"
  local wanted_name="$2"
  local query="${url#*\?}"
  local pair key value

  query="${query%%\#*}"

  local IFS='&'
  for pair in $query; do
    key="${pair%%=*}"
    value="${pair#*=}"

    if [[ "$key" == "$wanted_name" ]]; then
      url_decode "$value"
      return 0
    fi
  done

  return 1
}

authenticate() {
  local token_file="${SPOTTY_TOKEN_FILE:-.spotty-token.json}"
  local scopes="user-read-playback-state user-modify-playback-state user-library-modify"
  local verifier challenge state auth_url redirected_url code returned_state token_response

  if [[ -z "${SPOTIFY_CLIENT_ID:-}" ]]; then
    printf 'SPOTIFY_CLIENT_ID is missing. Run: bash spotty.sh setup\n' >&2
    return 1
  fi

  verifier="$(make_random_string)"
  challenge="$(
    printf '%s' "$verifier" |
      openssl dgst -sha256 -binary |
      base64url
  )"
  state="$(make_random_string)"

  auth_url="$(
    curl -sG "https://accounts.spotify.com/authorize" \
      --data-urlencode "client_id=$SPOTIFY_CLIENT_ID" \
      --data-urlencode "response_type=code" \
      --data-urlencode "redirect_uri=$SPOTIFY_REDIRECT_URI" \
      --data-urlencode "scope=$scopes" \
      --data-urlencode "state=$state" \
      --data-urlencode "code_challenge_method=S256" \
      --data-urlencode "code_challenge=$challenge" \
      -o /dev/null -w '%{url_effective}'
  )"

  printf '\nOpening Spotify in your default browser...\n'
printf 'If it does not open, visit this URL manually:\n%s\n\n' "$auth_url"

redirected_url="$(
  python "$PROJECT_DIR/scripts/callback_server.py" "$auth_url"
)"

  code="$(get_query_parameter "$redirected_url" "code")"
  returned_state="$(get_query_parameter "$redirected_url" "state")"

  if [[ -z "$code" ]]; then
    printf 'No authorization code was found in that URL.\n' >&2
    return 1
  fi

  if [[ "$returned_state" != "$state" ]]; then
    printf 'Security check failed: the state value does not match.\n' >&2
    return 1
  fi

  token_response="$(
    curl --silent --show-error --fail-with-body \
      --request POST "https://accounts.spotify.com/api/token" \
      --header "Content-Type: application/x-www-form-urlencoded" \
      --data-urlencode "grant_type=authorization_code" \
      --data-urlencode "code=$code" \
      --data-urlencode "redirect_uri=$SPOTIFY_REDIRECT_URI" \
      --data-urlencode "client_id=$SPOTIFY_CLIENT_ID" \
      --data-urlencode "code_verifier=$verifier"
  )"

  if ! jq -e '.access_token and .refresh_token' >/dev/null <<<"$token_response"; then
    printf 'Spotify did not return valid tokens:\n%s\n' "$token_response" >&2
    return 1
  fi

  umask 077
  jq --argjson saved_at "$(date +%s)" \
    '. + {saved_at: $saved_at}' \
    <<<"$token_response" > "$token_file"

  printf 'Signed in successfully. Tokens saved to %s\n' "$token_file"
}

load_access_token() {
  local token_file="${SPOTTY_TOKEN_FILE:-.spotty-token.json}"

  if [[ ! -f "$token_file" ]]; then
    printf 'you are not signed in. run ./spotty.sh auth\n' >&2
    return 1
  fi

  ACCESS_TOKEN="$(jq -r '.access_token // empty' "$token_file")"

  if [[ -z "$ACCESS_TOKEN" ]]; then
    printf 'no access token was found. run: ./spotty.sh\n' >&2
    return 1
  fi
}

search_tracks() {
  local query="$*"
  local response

  if [[ -z "$query" ]]; then
    printf 'usage: ./spotty.sh search <song, artist, album>\n' >&2
    return 1
  fi

  load_access_token

  if ! response="$(
    curl --silent --show-error --fail-with-body \
      --get "https://api.spotify.com/v1/search" \
      --header "Authorization: Bearer $ACCESS_TOKEN" \
      --data-urlencode "q=$query" \
      --data-urlencode "type=track" \
      --data-urlencode "limit=10"
  )"; then
    printf '\nSpotify returned this error:\n%s\n' "$response" >&2
    return 1
  fi

  if [[ "$(jq '.tracks.items | length' <<<"$response")" -eq 0 ]]; then
    printf 'no tracks found for: %s\n' "$query"
    return 0
  fi

  printf '\nsearch results for: %s\n\n' "$query"

  jq -r '
    .tracks.items[]
    | "\(.name) - \([.artists[].name] | join(", ")) | \(.album.name) | \(.uri)"
  ' <<<"$response"
}

list_devices() {
  local response

  load_access_token

  if ! response="$(
    curl --silent --show-error --fail-with-body \
      --header "Authorization: Bearer $ACCESS_TOKEN" \
      "https://api.spotify.com/v1/me/player/devices"
  )"; then
    printf 'Spotify device error:\n%s\n' "$response" >&2
    return 1
  fi

  if [[ "$(jq '.devices | length' <<<"$response")" -eq 0 ]]; then
    printf 'No Spotify devices found. Open Spotify on your computer or phone first.\n'
    return 0
  fi

  jq -r '
    .devices[]
    | "\(if .is_active then \"* ACTIVE\" else \"        \" end) | \(.name) | \(.type) | id: \(.id)"
  ' <<<"$response"
}

play_track() {
  local track_uri="${1:-}"
  local response
  local payload

  if [[ -z "$track_uri" ]]; then
    printf 'Usage: ./spotty.sh play <spotify:track:...>\n' >&2
    return 1
  fi

  if [[ "$track_uri" != spotify:track:* ]]; then
    printf 'That is not a Spotify track URI: %s\n' "$track_uri" >&2
    return 1
  fi

  load_access_token
  payload="$(jq -nc --arg uri "$track_uri" '{uris: [$uri]}')"

  if ! response="$(
    curl --silent --show-error --fail-with-body \
      --request PUT \
      --header "Authorization: Bearer $ACCESS_TOKEN" \
      --header "Content-Type: application/json" \
      --data "$payload" \
      "https://api.spotify.com/v1/me/player/play"
  )"; then
    printf 'Spotify playback error:\n%s\n' "$response" >&2
    return 1
  fi

  printf 'Playback command sent for: %s\n' "$track_uri"
}

case "${1:-help}" in
  check) check_dependencies ;;
  setup) setup ;;
  help|--help|-h) usage ;;
  auth) authenticate ;;
  search) search_tracks "${@:2}" ;;
  devices) list_devices ;;
  play) play_track "${2:-}" ;;
  *)
    printf 'Unknown command: %s\n\n' "$1" >&2
    usage >&2
    exit 2
    ;;
esac
