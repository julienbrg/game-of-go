#!/usr/bin/env bash
#
# Starts a local game: an Anvil node, the factory, the server and the web app.
# Ctrl-C stops everything. Written for bash 3.2, the one macOS has.

set -euo pipefail

ROOT="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
PLAY_DIR="$ROOT/.play"
LOG_DIR="$PLAY_DIR/logs"
TOKEN_FILE="$PLAY_DIR/claude.env"

NODE_URL=http://127.0.0.1:8545
SERVER_URL=http://127.0.0.1:3000
WEB_URL=http://localhost:3001
CHAIN_ID=31337
START_TIMEOUT=60

# Anvil's first two keys, which are public
PLAYER_KEY=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80
CLAUDE_KEY=0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d

names=()
pids=()
wrote_token=false

fail() {
  echo "error: $1" >&2
  exit 1
}

show_log() {
  [ -s "$LOG_DIR/$1.log" ] || return 0
  echo "The end of .play/logs/$1.log:" >&2
  tail -n 20 "$LOG_DIR/$1.log" >&2 || true
}

# Job control gives the command its own process group, so that its children can be stopped with it.
launch() {
  local name=$1
  shift
  set -m
  "$@" >"$LOG_DIR/$name.log" 2>&1 </dev/null &
  set +m
  names+=("$name")
  pids+=("$!")
}

# In the background, so that a signal interrupts it at once.
step() {
  local name=$1 message=$2 last
  shift 2
  echo "$message"
  launch "$name" "$@"
  last=$((${#pids[@]} - 1))
  if ! wait "${pids[last]}"; then
    show_log "$name"
    fail "$name failed"
  fi
  unset "names[last]" "pids[last]"
}

cleanup() {
  local status=$? i pid waited=0
  trap '' INT TERM HUP
  trap - EXIT
  set +e
  if [ "$wrote_token" = true ]; then rm -f "$TOKEN_FILE"; fi
  if [ "${#pids[@]}" -gt 0 ]; then
    echo
    echo "Stopping..."
    for ((i = ${#pids[@]} - 1; i >= 0; i--)); do
      kill -TERM -- "-${pids[i]}" 2>/dev/null
    done
    for pid in "${pids[@]}"; do
      while kill -0 -- "-$pid" 2>/dev/null; do
        if [ "$waited" -ge 50 ]; then
          kill -KILL -- "-$pid" 2>/dev/null
          break
        fi
        sleep 0.1
        waited=$((waited + 1))
      done
    done
    wait 2>/dev/null
  fi
  exit "$status"
}

require() {
  command -v "$1" >/dev/null 2>&1 || fail "$1 is missing. Install $2"
}

check_tools() {
  require forge "Foundry: https://getfoundry.sh/"
  require anvil "Foundry: https://getfoundry.sh/"
  require cargo "Rust: https://rustup.rs/"
  require node "Node.js: https://nodejs.org/"
  require pnpm "pnpm: https://pnpm.io/installation"

  # shellcheck disable=SC2016 # a JavaScript template
  node -e '
    const { engines } = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"))
    const wanted = engines.node.replace(">=", "")
    const [a, b] = [process.versions.node, wanted].map(v => v.split(".").map(Number))
    const i = a.findIndex((n, k) => n !== b[k])
    if (i >= 0 && a[i] < b[i]) {
      console.error(`error: Node.js ${wanted} or later is needed, and this is ${process.versions.node}`)
      process.exit(1)
    }
  ' "$ROOT/web/package.json" || exit 1

  if [ ! -f "$ROOT/contracts/lib/forge-std/src/Script.sol" ] ||
    [ ! -f "$ROOT/contracts/lib/openzeppelin-contracts/contracts/proxy/Clones.sol" ]; then
    fail "the submodules are missing. Run: git submodule update --init --recursive"
  fi
}

check_port() {
  if node -e '
    const { connect } = require("net")
    const attempt = host => new Promise(resolve => {
      const socket = connect({ host, port: Number(process.argv[1]), timeout: 1000 })
      const end = taken => () => { socket.destroy(); resolve(taken) }
      socket.on("connect", end(true)).on("error", end(false)).on("timeout", end(true))
    })
    Promise.all(["127.0.0.1", "::1"].map(attempt)).then(r => process.exit(r.includes(true) ? 0 : 1))
  ' "$1"; then
    fail "port $1, for $2, is already in use. To see what uses it: lsof -nP -iTCP:$1 -sTCP:LISTEN"
  fi
}

# Succeeds once the URL answers with a success. A second argument is posted as JSON.
answers() {
  node -e '
    const [url, body] = process.argv.slice(1)
    const post = body && { method: "POST", headers: { "content-type": "application/json" }, body }
    fetch(url, { ...post, signal: AbortSignal.timeout(10000) })
      .then(r => process.exit(r.ok ? 0 : 1), () => process.exit(1))
  ' "$@"
}

# Fails if one of the processes has stopped.
check_running() {
  local i
  for ((i = 0; i < ${#pids[@]}; i++)); do
    if ! kill -0 "${pids[i]}" 2>/dev/null; then
      show_log "${names[i]}"
      fail "${names[i]} has stopped"
    fi
  done
}

wait_for() {
  local name=$1 deadline=$((SECONDS + START_TIMEOUT))
  shift
  until answers "$@"; do
    check_running
    if [ "$SECONDS" -ge "$deadline" ]; then
      show_log "$name"
      fail "$name didn't answer within $START_TIMEOUT seconds"
    fi
    sleep 0.2
  done
  check_running
}

new_token() {
  node -e 'console.log(require("crypto").randomBytes(32).toString("hex"))'
}

in_dir() {
  cd "$ROOT/$1"
  shift
  exec "$@"
}

deploy() {
  export FOUNDRY_BROADCAST="$PLAY_DIR/broadcast"
  in_dir contracts forge script script/Go.s.sol:DeployGoFactory \
    --rpc-url "$NODE_URL" --broadcast --private-key "$PLAYER_KEY"
}

factory_address() {
  node -e '
    const { transactions } = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"))
    const { contractAddress } = transactions.find(t => t.contractName === "GoFactory")
    console.log(contractAddress)
  ' "$PLAY_DIR/broadcast/Go.s.sol/$CHAIN_ID/run-latest.json"
}

run_server() {
  export RPC_URL="$NODE_URL" CHAIN_ID FACTORY_ADDRESS PLAYER_KEY CLAUDE_KEY PLAYER_TOKEN CLAUDE_TOKEN
  export LISTEN="${SERVER_URL#http://}"
  in_dir server cargo run --locked
}

# The environment wins over web/.env.
run_web() {
  export SERVER_URL PLAYER_TOKEN BASE_URL="$WEB_URL"
  in_dir web pnpm "$1"
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

check_tools
check_port 8545 Anvil
check_port 3000 "the server"
check_port 3001 "the web app"

# Settings of the person's shell that would change what the tools do
for name in $(compgen -e | grep -E '^(FOUNDRY|DAPP|ETH)_' || true); do unset "$name"; done
unset NODE_ENV PLAYER_TOKEN CLAUDE_TOKEN FACTORY_ADDRESS BASE_URL
export NO_PROXY="127.0.0.1,localhost${NO_PROXY:+,$NO_PROXY}"

mkdir -p "$LOG_DIR"
# The games of each new node have the same addresses as those of the last one
rm -f "$PLAY_DIR/seen.json"

echo "The first start can take several minutes. Logs are in .play/logs/"
step contracts "Building the contracts..." in_dir contracts forge build
step server-build "Building the server..." in_dir server cargo build --locked
step web-install "Installing the web app..." in_dir web pnpm install --frozen-lockfile
PLAYER_TOKEN=""
step web-build "Building the web app..." run_web build

echo "Starting Anvil..."
launch anvil anvil --host 127.0.0.1 --port 8545 --chain-id "$CHAIN_ID" --silent
wait_for anvil "$NODE_URL" '{"jsonrpc":"2.0","id":1,"method":"eth_chainId","params":[]}'

step deploy "Deploying the factory..." deploy
FACTORY_ADDRESS="$(factory_address)"

PLAYER_TOKEN="$(new_token)"
CLAUDE_TOKEN="$(new_token)"

echo "Starting the server..."
launch server run_server
wait_for server "$SERVER_URL/v1/health"

echo "Starting the web app..."
launch web run_web start
# Goes through the web app to the server, with the player's token
wait_for web "$WEB_URL/api/v1/me"

rm -f "$TOKEN_FILE"
wrote_token=true
(
  umask 077
  printf 'SERVER_URL=%s\nCLAUDE_TOKEN=%s\n' "$SERVER_URL" "$CLAUDE_TOKEN" >"$TOKEN_FILE"
)

cat <<MESSAGE

Ready: $WEB_URL

1. Open a game there.
2. To invite Claude, start Claude Code from $ROOT and type /play-go

Ctrl-C stops everything, and the games are lost.
MESSAGE

while true; do
  check_running
  sleep 1
done
