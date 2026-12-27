# Game of Go

A complete, rules-enforcing implementation of the game of Go (19×19) in a single Solidity contract. Every rule is enforced onchain: legal move validation, captures, ko, end of game, dead-stone determination, and scoring.

Built with [Foundry](https://book.getfoundry.sh/).

- Live demo: https://go-onchain.netlify.app/
- UI repo: https://github.com/julienbrg/go-onchain

## Rules

- Tromp-Taylor mechanics: Black moves first, alternating turns, suicide forbidden, positional superko.
- Time limit per move, from 5 minutes to 30 days, set per game. Once it has elapsed, anyone can end the game in favor of the player who was waiting. A late move still counts until someone does.
- Area scoring (Chinese-style) with komi for White, from 0 to 50 points, set per game. Equal scores, possible with a whole-number komi, are a draw.
- Optional handicap of 2 to 9 stones, set per game. Black's stones start on the traditional star points and White moves first. White gets no compensation other than the komi.
- On game end, dead stones are proposed automatically (Bouzy influence analysis). Players can accept, let the scoring window elapse, or dispute once and settle it on the board.
- Either player can offer to cancel the game or call it a draw, and the game ends if the opponent accepts. An offer can be withdrawn, and lapses on the next move, pass or dispute.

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

Players have 3 days per move by default. Set `MOVE_TIME_LIMIT`, in seconds, to change it. The clock of the player who moves first starts at deployment.

Komi is 7.5 points by default. Set `KOMI_X2`, in half-points, to change it: `15` is 7.5 points. Set `HANDICAP` to a number of stones, from `2` to `9`, for a handicap game. Komi stays the same unless you change it too: `KOMI_X2=1`, half a point, is usual with a handicap.

## Play

Without a handicap, Black moves first. Here Black plays the 3-3 point (coordinates start at 0), using the address the deploy script printed:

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

## Support

Feel free to reach out: [Element](https://matrix.to/#/@julienbrg:matrix.org), [Farcaster](https://warpcast.com/julien-), [Telegram](https://t.me/julienbrg), [Twitter](https://twitter.com/julienbrg), [Discord](https://discordapp.com/users/julienbrg), or [LinkedIn](https://www.linkedin.com/in/julienberanger/).
