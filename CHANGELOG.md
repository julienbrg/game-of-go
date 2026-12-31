# Changelog

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- Install, Test and Run sections in the README, for the contracts, the server and the web app

### Removed

- Links to the live demo and its repository from the README

## [0.2.0] - 2026-12-31

### Added

- Docs, linked from the README: a guide to playing a full game on a local node, and the rules in detail
- Guides to playing against Claude, the server and the web app, and a recap of the very first game, in `docs/`
- Next.js web app in `web/`, from the genji template, on port 3001: it forwards `/api/v1/*` to the server with the player's token, which never reaches the browser, and its home page shows whether the server is reachable
- Rust server in `server/`, with axum and alloy: `GET /v1/health`, contract bindings, and startup checks of the chain and the factory
- Game reads on the server: `GET /v1/games`, `GET /v1/games/{id}` and `GET /v1/games/{id}/scoring`, where `{id}` is the number of a game or the address of its contract
- Game actions on the server, for two accounts that each have a key and an API token: `POST /v1/games` opens a game, `POST /v1/games/{id}/join` joins it, `POST /v1/games/{id}/actions` plays, passes or ends it, and `GET /v1/me` gives the account a token acts for. Contract errors are returned by name
- Game board in the web app: open a game as Black or White, wait for the opponent, then play and pass on a board that shows coordinates, the last move, captures and whose turn it is. Each game is at the address of its contract, under `BASE_URL`
- End of the game in the web app: the proposed score with dead stones marked, accepting or disputing it, resigning after a confirmation, and the result with the reason the game ended
- `/play-go`, a Claude Code skill that plays against the person: it joins the game opened for Claude, waits for its turns and plays until the game is over, choosing every move itself
- `scripts/play.sh`, one command to start a local game: it checks the tools and ports, builds what has changed, starts Anvil, deploys the factory, then starts the server and the web app. Ctrl-C stops everything
- CI job for the server: formatting, Clippy and tests
- CI job for the web app: formatting, lint and build

### Changed

- Shorten the README, whose guides and rules are now only in `docs/`
- Move the Foundry project to `contracts/`. Existing clones need `git submodule sync && git submodule update --init`, and projects that install this repository as a dependency need to update their import paths

## [0.1.0] - 2026-12-27

### Added

- `Go` contract enforcing the full rules on a 19x19 board: captures, positional superko, end of game, dead-stone determination and scoring
- Foundry tests, deployment script and CI
- Tests of seki positions, crowded boards played through to scoring, move legality and liberties on random boards, and gas ceilings: 2.5M for a move and 5.5M for the scoring pass
- Reason a game ended, score or resignation: `endReason()`, also in `getGameState()` and the `GameEnded` event
- Move clock: a time limit per move set per game, from 5 minutes to 30 days, `turnDeadline()`, the `TurnStarted` event, and `claimTimeout()` to end the game once the limit has elapsed
- Cancel and draw by agreement: `makeOffer()`, `withdrawOffer()` and `acceptOffer()`, the `Draw` and `Canceled` results, the `Agreement` end reason, and the standing offers in `blackOffer()`, `whiteOffer()` and `getGameState()`
- Scoring proposal in one call: `getScoringState()` returns the proposed scores, the stones marked dead, the acceptances and the deadline
- Komi and handicap set per game: `komiX2()`, from 0 to 50 points in half-points, and `handicap()`, 2 to 9 stones on the traditional star points, after which White moves first
- `GoFactory`: open a game for a given opponent or for anyone, join or withdraw it, and list games, overall and by player. A game and its clock start when the opponent joins, and each one is a minimal proxy, with OpenZeppelin Contracts v5.7.0: opening and joining cost 1.6M gas under the Amsterdam rules, down from 20.6M for a full deployment
- `remappings.txt`, so editors resolve the OpenZeppelin and forge-std imports as Forge does

### Changed

- Move the project from Hardhat to Foundry, with solc pinned to 0.8.39
- `getGameState()` returns a struct
- `Go` is set up by `initialize()` instead of its constructor, with its settings in an `Options` struct, and `komiX2()` replaces the `KOMI_X2` constant
- The deployment script deploys the factory instead of a game
- Equal scores, possible with a whole-number komi, are a draw

### Fixed

- Scoring pass of `Go` exceeding the 16,777,216 gas cap per transaction of Ethereum mainnet and Sepolia: it now costs 2.5M to 3.2M gas after 12 to 250 random moves, down from 16.8M to 27.6M, with the same verdicts
- `disputeScore()` leaving the rejected verdict in place: the proposed scores, dead stones and scoring deadline are now cleared
- Rules described as Tromp-Taylor in the README and the `Go` header: they are based on it, and the differences are now listed

### Removed

- Previous `Go` contract, previous `GoFactory` and their recorded Sepolia deployments
