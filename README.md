# Game of Go

A complete, rules-enforcing implementation of the game of Go (19×19) in a single Solidity contract, with a factory to open, join and list games. Every rule is enforced onchain: legal move validation, captures, ko, end of game, dead-stone determination, and scoring.

Built with [Foundry](https://book.getfoundry.sh/).

- Live demo: https://go-onchain.netlify.app/
- UI repo: https://github.com/julienbrg/go-onchain

## Play against Claude

One command starts a local game. You need [Foundry](https://getfoundry.sh/), [Rust](https://rustup.rs/), [Node.js](https://nodejs.org/) 24.22.1 or later, [pnpm](https://pnpm.io/) and [Claude Code](https://code.claude.com/docs/en/overview):

```shell
git clone --recurse-submodules https://github.com/julienbrg/game-of-go.git
cd game-of-go
./scripts/play.sh
```

It builds what has changed, starts an Anvil node, deploys the factory, then starts the server and the web app. The first start can take several minutes, and needs Internet access.

1. Open http://localhost:3001 and start a game as Black or White.
2. In another terminal, start Claude Code from the root of the repository and type `/play-go`. Claude joins the newest game opened for it, waits for its turns and plays until the game is over. To pick a game, add its number: `/play-go 0`.
3. Answer on the board, and leave the Claude Code session open while you play.

Claude runs on Opus 5.6 and chooses every move itself, with no Go engine. If its session stops, type `/play-go` again, in the same session or a new one: Claude resumes the game.

Ctrl-C stops everything. **Stopping Anvil loses the games**, since they only exist on that node.

The command needs ports 8545, 3000 and 3001. It creates new API tokens each time, and doesn't use or change your `.env` files. The logs are in `.play/logs/`.

To start each part yourself, see [Deploy](#deploy), [Server](#server) and [Web app](#web-app).

## Docs

- [Get started](docs/get-started.md): play a full game on a local node, from deploying the factory to the final score
- [Rules](docs/rules.md): the rules in detail, as the contract enforces them

## Rules

Based on the [Tromp-Taylor rules](https://tromp.github.io/go.html), with [differences](#differences-from-tromp-taylor):

- Black moves first, players alternate, and two consecutive passes end play. Suicide is forbidden, and no move may recreate an earlier board position (positional superko).
- Time limit per move, from 5 minutes to 30 days, set per game. Once it has elapsed, anyone can end the game in favor of the player who was waiting. A late move still counts until someone does.
- Area scoring (Chinese-style) with komi for White, from 0 to 50 points, set per game. Equal scores, possible with a whole-number komi, are a draw.
- Optional handicap of 2 to 9 stones, set per game. Black's stones start on the traditional star points and White moves first. White gets no compensation other than the komi.
- When play ends, the contract marks dead stones automatically (Bouzy influence analysis) and proposes a score without them. It is final once both players accept it, or once anyone finalizes it after the 24-hour scoring window.
- Until the score is final, either player can dispute it, but only one dispute is possible per game. Play resumes with the disputer to move, and after the next two consecutive passes the board is scored as it stands.
- Either player can resign at any time before the game is finished.
- Either player can offer to cancel the game or call it a draw, and the game ends if the opponent accepts. An offer can be withdrawn, and lapses on the next move, pass or dispute.

### Differences from Tromp-Taylor

- **Suicide** is forbidden. Tromp-Taylor allows it.
- **Dead stones** are removed automatically. Tromp-Taylor scores the board as it stands, or, in an optional amendment, lets the players agree on which points to empty after two consecutive passes. Here they can't choose the stones, and a score nobody disputes can be finalized without their agreement.
- **After a dispute**, the disputer moves next even if they passed last, and the next two consecutive passes always end the game as it stands. In the amendment, turns keep alternating, and it takes four consecutive passes to end the game without an agreement.
- **Handicap stones** have fixed places. In Tromp-Taylor, they are consecutive moves that Black plays anywhere.
- **Timeout, resignation and agreement** can also end a game. Tromp-Taylor doesn't cover them.

Komi is not a difference: Tromp-Taylor allows it by prior agreement.

## Layout

| Folder | Contents |
| --- | --- |
| [`contracts/`](contracts) | The Solidity contracts, a [Foundry](https://getfoundry.sh/) project |
| [`server/`](server) | A Rust server in front of the contracts, which plays for two accounts |
| [`web/`](web) | A [Next.js](https://nextjs.org/) web app to open a game and play it to the end |
| [`.claude/skills/play-go/`](.claude/skills/play-go) | A [Claude Code](https://code.claude.com/docs/en/overview) skill that plays the opponent |
| [`scripts/`](scripts) | The command that starts a local game |
| [`docs/`](docs) | Guides |

## Install

```shell
git clone --recurse-submodules https://github.com/julienbrg/game-of-go.git
cd game-of-go/contracts
```

Run all the commands below from `contracts/`.

If you cloned the repository before the contracts moved there, run `git submodule sync && git submodule update --init`.

## Build

```shell
forge build
```

## Test

```shell
forge test
```

## Format

```shell
forge fmt
```

## Deploy

One `GoFactory` serves every game. It deploys the `Go` contract once, and each game is a [minimal proxy](https://eips.ethereum.org/EIPS/eip-1167) to it, created when the opponent joins.

Start a local node:

```shell
anvil
```

In another shell, deploy the factory with Anvil's first default account:

```shell
forge script script/Go.s.sol:DeployGoFactory --rpc-url http://127.0.0.1:8545 --broadcast \
  --private-key 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80
```

This is a public Anvil test key. Never use it on a live network.

## Open and join a game

Open a game for a given opponent, here Anvil's second account, or for anyone with the zero address. `true` means you play Black. The options are the time limit per move in seconds (`259200` is 3 days), the komi in half-points (`15` is 7.5 points) and the handicap (`0`, or `2` to `9` stones):

```shell
cast send <FACTORY_ADDRESS> "openGame(address,bool,(uint256,uint256,uint256))" \
  0x70997970C51812dc3A010C7d01b50e0d17dc79C8 true "(259200,15,0)" \
  --rpc-url http://127.0.0.1:8545 \
  --private-key 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80
```

Komi stays the same with a handicap unless you change it too: `1`, half a point, is usual.

Games are numbered from 0, and the `GameOpened` event has the id of yours. An open game doesn't expire, and your clock may start as soon as someone joins, even if you are away. `withdrawGame(uint256)` takes it back, as long as nobody has joined it.

The opponent joins the game by its id. This starts the game, and the clock of the player who moves first:

```shell
cast send <FACTORY_ADDRESS> "joinGame(uint256)" 0 \
  --rpc-url http://127.0.0.1:8545 \
  --private-key 0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d
```

Read the game. The last value is the address of its `Go` contract:

```shell
cast call <FACTORY_ADDRESS> \
  "getGame(uint256)((address,uint32,uint8,uint8,bool,uint8,address,address))" 0 \
  --rpc-url http://127.0.0.1:8545
```

`getGames(offset, limit)` lists all games, open, started or withdrawn, and `getGamesOf(player, offset, limit)` those a player opened or joined. A game opened for you is not in your list until you join it: look for `GameOpened` events with your address as the opponent.

## Play

Without a handicap, Black moves first. Here Black plays the 3-3 point (coordinates start at 0), using the address of the game:

```shell
cast send <GO_ADDRESS> "play(uint256,uint256)" 2 2 \
  --rpc-url http://127.0.0.1:8545 \
  --private-key 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80
```

`turnDeadline()` returns the time the player to move has to act by. Once it has passed, anyone can end the game:

```shell
cast send <GO_ADDRESS> "claimTimeout()" \
  --rpc-url http://127.0.0.1:8545 \
  --private-key 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80
```

Either player can offer to cancel the game (`1`) or call it a draw (`2`). Offer after your own move rather than before it, since any move makes the offer lapse:

```shell
cast send <GO_ADDRESS> "makeOffer(uint8)" 2 \
  --rpc-url http://127.0.0.1:8545 \
  --private-key 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80
```

The opponent accepts by naming the same kind of offer, here with the key of Anvil's second account:

```shell
cast send <GO_ADDRESS> "acceptOffer(uint8)" 2 \
  --rpc-url http://127.0.0.1:8545 \
  --private-key 0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d
```

`withdrawOffer()` takes an offer back.

## Server

The server needs [Rust](https://rustup.rs/), whose version is pinned in [`server/rust-toolchain.toml`](server/rust-toolchain.toml). Its contract bindings come from Foundry's output, so run `forge build` first.

With Anvil running and the factory [deployed](#deploy), create the configuration from `server/`:

```shell
cp .env.example .env
```

Set these in `.env`:

| Variable | Purpose |
| --- | --- |
| `FACTORY_ADDRESS` | Address printed by the deployment script |
| `PLAYER_KEY`, `CLAUDE_KEY` | Private keys of the two accounts the server plays for. The example has Anvil's first two, which are public: never use them on a live network |
| `PLAYER_TOKEN`, `CLAUDE_TOKEN` | API tokens of these accounts, at least 32 characters each. Generate each one with `openssl rand -hex 32` |

Then start the server:

```shell
set -a && source .env && set +a
cargo run
```

In another shell:

```shell
curl http://127.0.0.1:3000/v1/health
```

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

### Play through the server

`/v1/me` and every `POST` need the token of a player, which decides who acts. Reads don't. With `PLAYER_TOKEN` set in your shell, open a game as Black that anyone can join:

```shell
curl http://127.0.0.1:3000/v1/games \
  -H "Authorization: Bearer $PLAYER_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{ "color": "black" }'
```

`opponent` reserves the game for an address. `moveTimeLimit`, `komi` and `handicap` are 3 days, 7.5 points and 0 by default.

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

The server simulates each transaction, sends it, and answers once it is mined, with its hash and block. Errors have a `code` and a `message`:

| Status | Codes |
| --- | --- |
| `400` | `InvalidBody`, `InvalidQuery` |
| `401` | `Unauthorized`: the token is missing or wrong |
| `404` | `NoSuchGame` |
| `409` | `StaleMoveCount`, `GameNotStarted`, `NotInScoringPhase` when reading the score, or `TransactionReverted` if the game changed before the transaction was mined |
| `422` | `InvalidOptions`, or the [error of the contract](docs/get-started.md#common-errors), such as `KoViolation` |
| `502` | `TransactionRefused`: the account may lack ETH |
| `503` | `NodeUnavailable` |
| `504` | `TransactionUnconfirmed`: it may have been sent, so read the game before trying again |

Keep the server on localhost: it has no encryption, and a token is enough to play for its account. It refuses to start on Ethereum mainnet.

Run its tests, which start their own Anvil, with `cargo test`.

## Web app

The web app needs [Node.js](https://nodejs.org/) 24.22.1 or later and [pnpm](https://pnpm.io/). From `web/`:

```shell
cp .env.example .env
pnpm install
pnpm dev
```

Open http://localhost:3001. The home page shows whether the [server](#server) and its Ethereum node are reachable, and opens a game against the server's other account, as Black or White, with a 7.5 komi, no handicap and 3 days per move.

The game waits at `/games/<id>` until the opponent joins, which can be [Claude](#play-against-claude). It then moves to `/<address>`, the address of its `Go` contract. Click a point to play there, or move with the arrow keys and press Enter. The page follows the opponent's moves on its own.

After two passes in a row, the page shows the proposed score and marks the stones considered dead with a cross. Accept it, or dispute it to resume play: a game can only be disputed once, and then every stone left on the board counts. You can also resign at any time. Claiming a timeout and finalizing a score the opponent doesn't answer are only possible through the [server](#server) for now.

The browser calls `/api/v1/*` on the web app, which forwards to the server and adds the player's token. The settings are in `.env`:

| Variable | Purpose |
| --- | --- |
| `SERVER_URL` | Address of the server, `http://127.0.0.1:3000` by default |
| `PLAYER_TOKEN` | The player's API token, the same as `PLAYER_TOKEN` in `server/.env`. Never sent to the browser |
| `BASE_URL` | Address of the web app in links and page metadata, `http://localhost:3001` by default. Set it before `pnpm build` too |

Anyone who can open the web app acts as the player, so it only listens on localhost.

## Claude Code skill

[`/play-go`](.claude/skills/play-go/SKILL.md) works with the [server](#server) however you started it. It reads `CLAUDE_TOKEN` from the environment, then from `.play/claude.env`, which `scripts/play.sh` writes and deletes when it stops, then from `server/.env`. It doesn't use your token or either key.

## Support

Feel free to reach out: [Element](https://matrix.to/#/@julienbrg:matrix.org), [Farcaster](https://warpcast.com/julien-), [Telegram](https://t.me/julienbrg), [Twitter](https://twitter.com/julienbrg), [Discord](https://discordapp.com/users/julienbrg), or [LinkedIn](https://www.linkedin.com/in/julienberanger/).
