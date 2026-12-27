# Changelog

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- `Go` contract enforcing the full rules on a 19x19 board: captures, positional superko, end of game, dead-stone determination and scoring
- Foundry tests, deployment script and CI
- Tests of seki positions, crowded boards played through to scoring, move legality and liberties on random boards, and gas ceilings: 2.5M for a move and 5.5M for the scoring pass
- Reason a game ended, score or resignation: `endReason()`, also in `getGameState()` and the `GameEnded` event
- Move clock: a time limit per move set at deployment, from 5 minutes to 30 days (3 days by default in the deployment script), `turnDeadline()`, the `TurnStarted` event, and `claimTimeout()` to end the game once the limit has elapsed
- Cancel and draw by agreement: `makeOffer()`, `withdrawOffer()` and `acceptOffer()`, the `Draw` and `Canceled` results, the `Agreement` end reason, and the standing offers in `blackOffer()`, `whiteOffer()` and `getGameState()`
- Scoring proposal in one call: `getScoringState()` returns the proposed scores, the stones marked dead, the acceptances and the deadline
- Komi and handicap set at deployment: `komiX2()`, from 0 to 50 points in half-points, and `handicap()`, 2 to 9 stones on the traditional star points, after which White moves first

### Changed

- Move the project from Hardhat to Foundry, with solc pinned to 0.8.39
- `getGameState()` returns a struct
- The `Go` constructor takes its settings as an `Options` struct, and `komiX2()` replaces the `KOMI_X2` constant
- Equal scores, possible with a whole-number komi, are a draw

### Fixed

- Scoring pass of `Go` exceeding the 16,777,216 gas cap per transaction of Ethereum mainnet and Sepolia: it now costs 2.5M to 3.2M gas after 12 to 250 random moves, down from 16.8M to 27.6M, with the same verdicts
- `disputeScore()` leaving the rejected verdict in place: the proposed scores, dead stones and scoring deadline are now cleared

### Removed

- Previous `Go` contract, `GoFactory` and their recorded Sepolia deployments
