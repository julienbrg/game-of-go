# Game of Go

A complete, rules-enforcing implementation of the game of Go (19×19) in a single Solidity contract, with a factory to open, join and list games. Every rule is enforced onchain: legal move validation, captures, ko, end of game, dead-stone determination, and scoring.

## Quick start

Play a local game against Claude, with [Foundry](https://getfoundry.sh/), [Rust](https://rustup.rs/), [Node.js](https://nodejs.org/), [pnpm](https://pnpm.io/) and [Claude Code](https://code.claude.com/docs/en/overview) installed:

```shell
git clone --recurse-submodules https://github.com/julienbrg/game-of-go.git
cd game-of-go
./scripts/play.sh
```

Then follow [Play against Claude](docs/play-against-claude.md).

## Install

With the repository cloned and the tools of the [quick start](#quick-start) installed, run each block from the root of the repository. Build the contracts first: the server needs their output.

Contracts:

```shell
cd contracts
forge build
```

Server:

```shell
cd server
cargo build
```

Web app:

```shell
cd web
pnpm install
```

## Test

Contracts:

```shell
cd contracts
forge test
```

Server, whose tests start their own Anvil node:

```shell
cd server
cargo test
```

The web app has no tests yet, only checks:

```shell
cd web
pnpm format:check
pnpm lint
pnpm build
```

## Run

`./scripts/play.sh` runs everything at once. To run each part yourself, use one terminal for each, in this order.

Contracts: start a local node with `anvil`, then deploy the factory from another terminal, with Anvil's first key, which is public:

```shell
cd contracts
forge script script/Go.s.sol:DeployGoFactory --rpc-url http://127.0.0.1:8545 --broadcast \
  --private-key 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80
```

Server: run `cp .env.example .env` in `server/`, set `FACTORY_ADDRESS`, `PLAYER_TOKEN` and `CLAUDE_TOKEN` in `.env` ([details](docs/server.md#start)), then:

```shell
cd server
set -a && source .env && set +a
cargo run
```

Web app: run `cp .env.example .env` in `web/`, set the same `PLAYER_TOKEN` in `.env` ([details](docs/web-app.md#start)), then:

```shell
cd web
pnpm dev
```

Open http://localhost:3001.

## Documentation

- [Play against Claude](docs/play-against-claude.md): start a local game in the browser
- [Get started](docs/get-started.md): play a full game with the contracts alone, from the command line
- [Rules](docs/rules.md): the rules in detail, as the contract enforces them
- [Server](docs/server.md): set up and use the HTTP API
- [Web app](docs/web-app.md): set up and use the web app
- [Very first game](docs/very-first-game.md): a recap of the first full game, against Claude

## Layout

| Folder | Contents |
| --- | --- |
| [`contracts/`](contracts) | The Solidity contracts, a [Foundry](https://getfoundry.sh/) project |
| [`server/`](server) | A Rust server in front of the contracts, which plays for two accounts |
| [`web/`](web) | A [Next.js](https://nextjs.org/) web app to open a game and play it to the end |
| [`.claude/skills/play-go/`](.claude/skills/play-go) | A [Claude Code](https://code.claude.com/docs/en/overview) skill that plays the opponent |
| [`scripts/`](scripts) | The command that starts a local game |
| [`docs/`](docs) | Documentation |

## License

GPL-3.0

## Contact

**Julien Béranger** ([GitHub](https://github.com/julienbrg))

- Element: [@julienbrg:matrix.org](https://matrix.to/#/@julienbrg:matrix.org)
- Farcaster: [julien-](https://warpcast.com/julien-)
- Telegram: [@julienbrg](https://t.me/julienbrg)
