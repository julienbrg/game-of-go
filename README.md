# Game of Go

A complete, rules-enforcing implementation of the game of Go (19×19) in a single Solidity contract. Every rule is enforced onchain: legal move validation, captures, ko, end of game, dead-stone determination, and scoring.

Built with [Foundry](https://book.getfoundry.sh/).

- Live demo: https://go-onchain.netlify.app/
- UI repo: https://github.com/julienbrg/go-onchain

## Rules

- Tromp-Taylor mechanics: Black moves first, alternating turns, suicide forbidden, positional superko.
- Area scoring (Chinese-style) with 7.5 komi for White.
- On game end, dead stones are proposed automatically (Bouzy influence analysis). Players can accept, let the scoring window elapse, or dispute once and settle it on the board.

## Install

```shell
git clone --recurse-submodules https://github.com/julienbrg/game-of-go.git
```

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

Each game is its own deployment, for two player addresses.

Start a local node:

```shell
anvil
```

In another shell, deploy with two of Anvil's default accounts:

```shell
BLACK_ADDRESS=0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266 \
WHITE_ADDRESS=0x70997970C51812dc3A010C7d01b50e0d17dc79C8 \
forge script script/Go.s.sol:DeployGo --rpc-url http://127.0.0.1:8545 --broadcast \
  --private-key 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80
```

This is a public Anvil test key. Never use it on a live network.

## Play

Black plays the 3-3 point (coordinates start at 0), using the address the deploy script printed:

```shell
cast send <GO_ADDRESS> "play(uint256,uint256)" 2 2 \
  --rpc-url http://127.0.0.1:8545 \
  --private-key 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80
```

## Support

Feel free to reach out: [Element](https://matrix.to/#/@julienbrg:matrix.org), [Farcaster](https://warpcast.com/julien-), [Telegram](https://t.me/julienbrg), [Twitter](https://twitter.com/julienbrg), [Discord](https://discordapp.com/users/julienbrg), or [LinkedIn](https://www.linkedin.com/in/julienberanger/).
