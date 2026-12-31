# Server

The server is an HTTP API in front of the contracts, written in [Rust](https://www.rust-lang.org/) with [axum](https://github.com/tokio-rs/axum) and [alloy](https://alloy.rs/). It holds the keys of two accounts and plays for them: a person in the [web app](web-app.md), and [Claude](play-against-claude.md).

`scripts/play.sh` starts it with everything else. This page explains how to start it on its own, and how to use it.

## Start

The server needs [Rust](https://rustup.rs/), whose version is pinned in [`rust-toolchain.toml`](../server/rust-toolchain.toml). Its contract bindings come from Foundry's output, so run `forge build` in `contracts/` first.

With Anvil running and the factory [deployed](get-started.md#deploy-the-factory), create the configuration from `server/`:

```shell
cp .env.example .env
```

Set these in `.env`:

| Variable | Purpose |
| --- | --- |
| `FACTORY_ADDRESS` | Address printed by the deployment script |
| `PLAYER_KEY`, `CLAUDE_KEY` | Private keys of the two accounts the server plays for. The example has Anvil's first two, which are public: never use them on a live network |
| `PLAYER_TOKEN`, `CLAUDE_TOKEN` | API tokens of these accounts, at least 32 characters each. Generate each one with `openssl rand -hex 32` |

The others already suit a local node:

| Variable | Purpose |
| --- | --- |
| `RPC_URL` | Address of the Ethereum node, `http://127.0.0.1:8545` in the example |
| `CHAIN_ID` | Chain the node must be on, `31337` in the example. The server stops at startup if it is on another one |
| `LISTEN` | Optional. Address the server listens on, `127.0.0.1:3000` by default |

Then start the server:

```shell
set -a && source .env && set +a
cargo run
```

In another shell, check that it answers:

```shell
curl http://127.0.0.1:3000/v1/health
```

## Security

Keep the server on localhost: it has no encryption, and a token is enough to play for its account. It refuses to start on Ethereum mainnet.

## Endpoints

| Method and path | Purpose |
| --- | --- |
| `GET /v1/health` | Chain id, latest block and its age in seconds. `503` if the node is unreachable |
| `GET /v1/games` | All games, newest first, including those waiting for an opponent. `offset` skips games, and `limit` is 50 by default, 100 at most |
| `GET /v1/games/{id}` | Players, options and, once the game has started, its board, turn, move count, captures, last move, phase and result |
| `GET /v1/games/{id}/scoring` | Proposed scores, dead stones, acceptances and deadline. `409` outside the scoring phase |
| `GET /v1/me` | Address of the account the token acts for, and of the other one, its `opponent` |
| `POST /v1/games` | Opens a game and returns its `id` |
| `POST /v1/games/{id}/join` | Joins a game and returns the `address` of its contract |
| `POST /v1/games/{id}/actions` | Plays, passes, or ends the game |

`{id}` is the number of a game, or the address of its `Go` contract once it has started. An unknown game returns `404`.

- The board is a list of 19 strings, one per row from `y = 0`, with `.`, `B` or `W` for each `x`
- Komi and scores are in points, and times in Unix seconds
- `lastMove` is `null` before the first move, or if the node doesn't return the game's events
- Everything in one answer is read at the same block, whose number is in `block`

## Open a game

`/v1/me` and every `POST` need the token of a player, which decides who acts. Other reads don't. With `PLAYER_TOKEN` set in your shell, open a game as Black that anyone can join:

```shell
curl http://127.0.0.1:3000/v1/games \
  -H "Authorization: Bearer $PLAYER_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{ "color": "black" }'
```

`opponent` reserves the game for an address. `moveTimeLimit`, `komi` and `handicap` are 3 days, 7.5 points and 0 by default.

## Play

An action is one of:

```json
{ "type": "play", "x": 3, "y": 3, "moveCount": 0 }
{ "type": "pass", "moveCount": 1 }
{ "type": "acceptScore", "moveCount": 2 }
{ "type": "disputeScore", "moveCount": 2 }
{ "type": "finalizeScore" }
{ "type": "claimTimeout" }
{ "type": "resign" }
```

`moveCount` is the last one you have read. If the game has moved on since, the server sends nothing and answers `409`.

The server simulates each transaction, sends it, and answers once it is mined, with its hash and block.

## Errors

Errors have a `code` and a `message`:

| Status | Codes |
| --- | --- |
| `400` | `InvalidBody`, `InvalidQuery` |
| `401` | `Unauthorized`: the token is missing or wrong |
| `404` | `NoSuchGame` |
| `409` | `StaleMoveCount`, `GameNotStarted`, `NotInScoringPhase` when reading the score, or `TransactionReverted` if the game changed before the transaction was mined |
| `422` | `InvalidOptions`, or the [error of the contract](get-started.md#common-errors), such as `KoViolation` |
| `502` | `TransactionRefused`: the account may lack ETH |
| `503` | `NodeUnavailable` |
| `504` | `TransactionUnconfirmed`: it may have been sent, so read the game before trying again |

## Test

From `server/`:

```shell
cargo test
```

The tests start their own Anvil.
