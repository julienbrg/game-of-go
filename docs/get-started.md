# Get started

This guide plays a short game between two accounts on your own machine. It uses [Foundry](https://getfoundry.sh/): `forge` builds and deploys the contracts, `anvil` runs a local [Ethereum](https://ethereum.org/) node, and `cast` sends the transactions.

To play against Claude in the browser instead, [one command](play-against-claude.md) starts everything.

The [rules](rules.md) are described separately.

## Install

You need [Git](https://git-scm.com/) and [Foundry](https://getfoundry.sh/). Clone the repository with its submodules, then build and test it:

```shell
git clone --recurse-submodules https://github.com/julienbrg/game-of-go.git
cd game-of-go/contracts
forge build
forge test
```

If you cloned without `--recurse-submodules`, run `git submodule update --init --recursive`. If you cloned before the contracts moved to `contracts/`, run `git submodule sync && git submodule update --init`.

`forge fmt` formats the contracts.

## Deploy the factory

Start a local node and leave it running:

```shell
anvil
```

In a second terminal, from `contracts/`, set the node's address, the keys of the first two accounts Anvil creates, and White's address. Black is the first account, White the second:

```shell
export ETH_RPC_URL=http://127.0.0.1:8545
export BLACK_KEY=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80
export WHITE=0x70997970C51812dc3A010C7d01b50e0d17dc79C8
export WHITE_KEY=0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d
```

These keys are public. Never use them on a live network.

Deploy `GoFactory`, which creates and lists all the games. It deploys the `Go` contract once, and each game is a [minimal proxy](https://eips.ethereum.org/EIPS/eip-1167) to it, created when the opponent joins:

```shell
forge script script/Go.s.sol:DeployGoFactory --rpc-url $ETH_RPC_URL --broadcast \
  --private-key $BLACK_KEY
```

Copy the address printed after `GoFactory deployed at:`:

```shell
export FACTORY=<FACTORY_ADDRESS>
```

## Open and join a game

Black opens a game for White:

```shell
cast send $FACTORY "openGame(address,bool,(uint256,uint256,uint256))" \
  $WHITE true "(259200,15,0)" --private-key $BLACK_KEY
```

| Argument | Here | Meaning |
| --- | --- | --- |
| Opponent | `$WHITE` | The only account that can join. With the zero address, anyone can |
| Color | `true` | The opener plays Black. `false` for White |
| Time limit | `259200` | Seconds per move, here 3 days. From 5 minutes to 30 days |
| Komi | `15` | In half-points, here 7.5 points. From `0` to `100` |
| Handicap | `0` | Black stones on the board at the start: `0`, or `2` to `9` |

Komi doesn't change by itself with a handicap: `1`, half a point, is usual.

Games are numbered from 0, so this one is game 0. The `GameOpened` event has the id of each new game. White joins it, which starts the game and Black's clock:

```shell
cast send $FACTORY "joinGame(uint256)" 0 --private-key $WHITE_KEY
```

Until then, Black could have taken the game back with `withdrawGame(uint256)`. An open game doesn't expire, and your clock may start as soon as someone joins, even if you are away.

Each game has its own `Go` contract. Its address is the last value returned by:

```shell
cast call $FACTORY \
  "getGame(uint256)((address,uint32,uint8,uint8,bool,uint8,address,address))" 0
```

```shell
export GO=<GO_ADDRESS>
```

From here on, the players only use this contract.

### List games

`GoFactory` has two calls:

| Call | Returns |
| --- | --- |
| `getGames(offset, limit)` | All games: open, started or withdrawn |
| `getGamesOf(player, offset, limit)` | The games a player opened or joined |

A game opened for you is not in your list until you join it. To find it, look for `GameOpened` events with your address as the opponent.

## Play

`play(x, y)` places a stone. Both coordinates go from 0 to 18, starting from the upper left corner. Black plays, then White:

```shell
cast send $GO "play(uint256,uint256)" 3 3 --private-key $BLACK_KEY
cast send $GO "play(uint256,uint256)" 15 15 --private-key $WHITE_KEY
```

Reading the game is free:

```shell
cast call $GO "stateAt(uint256,uint256)(uint8)" 3 3
cast call $GO "turn()(address)"
cast call $GO "turnDeadline()(uint40)"
cast call $GO "isLegalMove(uint256,uint256)(bool)" 3 3
```

These return, in order:

- `1`: there is a black stone at (3, 3). An empty point is `0`, a white stone `2`
- Black's address: it is their turn again
- the time Black has to act by, in [Unix time](https://en.wikipedia.org/wiki/Unix_time)
- `false`: Black can't play at (3, 3), since the point is occupied

`getBoard()` returns all 361 points at once, indexed by `y * 19 + x`, and `getGameState()` returns the board with the rest of the state.

## End the game

Two passes in a row end play:

```shell
cast send $GO "pass()" --private-key $BLACK_KEY
cast send $GO "pass()" --private-key $WHITE_KEY
```

The contract then marks the stones it considers dead and proposes a score, in half-points:

```shell
cast call $GO "phase()(uint8)"
cast call $GO "proposedBlackScoreX2()(int256)"
cast call $GO "proposedWhiteScoreX2()(int256)"
```

The phase is `1`, scoring. Black has `2`, which is 1 point, and White has `17`, which is 8.5 points with the komi.

Each player has one stone and no territory yet, so the komi decides. Both players accept, and the game is over:

```shell
cast send $GO "acceptScore()" --private-key $BLACK_KEY
cast send $GO "acceptScore()" --private-key $WHITE_KEY
```

If a player doesn't answer, anyone can call `finalizeScore()` after 24 hours. A player who disagrees can call `disputeScore()` instead, which [resumes play](rules.md#disputes).

Read the result:

```shell
cast call $GO "phase()(uint8)"
cast call $GO "result()(uint8)"
cast call $GO "endReason()(uint8)"
```

They return `2`, `2` and `1`: the game is finished, White wins, by score. `blackScoreX2()` and `whiteScoreX2()` hold the final scores.

| Value | `phase()` | `result()` | `endReason()` |
| --- | --- | --- | --- |
| `0` | Playing | None yet | None yet |
| `1` | Scoring | Black wins | Score |
| `2` | Finished | White wins | Resignation |
| `3` | | Draw | Timeout |
| `4` | | Canceled | Agreement |

## Other ways to end a game

| Call | Who | When |
| --- | --- | --- |
| `resign()` | Either player | Any time before the end |
| `claimTimeout()` | Anyone | Once the player to move has run out of time |
| `makeOffer(uint8)` | Either player | Any time before the end: `1` to cancel the game, `2` for a draw |
| `acceptOffer(uint8)` | The other player | While the offer stands, with the same number |

An offer lapses on the next move, pass or dispute, so make it after your own move rather than before it. `withdrawOffer()` takes it back. For example, in a game that isn't over, Black offers a draw and White accepts:

```shell
cast send $GO "makeOffer(uint8)" 2 --private-key $BLACK_KEY
cast send $GO "acceptOffer(uint8)" 2 --private-key $WHITE_KEY
```

To try a timeout without waiting, join a new game and move Anvil's clock past the time limit:

```shell
cast rpc evm_increaseTime 259201
cast rpc evm_mine
```

## Common errors

| Error | Meaning |
| --- | --- |
| `NotYourTurn` | The other player is to move |
| `NotAPlayer` | This account doesn't play in this game |
| `GameNotActive` | The game isn't in a phase that allows this call |
| `Occupied` | There is already a stone there |
| `OffBoard` | A coordinate is above 18 |
| `SuicideForbidden` | The stone would have no [liberty](rules.md#captures) |
| `KoViolation` | The move would [repeat an earlier position](rules.md#ko) |
| `MoveTimeNotElapsed` | The player to move still has time |
| `NotInScoringPhase` | Two passes in a row haven't ended play yet, or the game is over |
| `ScoringWindowStillOpen` | The 24 hours aren't over |
| `NoSuchOffer` | There is no such offer to accept or withdraw |
| `GameNotOpen` | The game has already been joined or withdrawn |
| `ReservedForAnotherPlayer` | The game was opened for someone else |
| `CannotPlayYourself` | You can't be your own opponent |
| `NotTheOpener` | Only the player who opened the game can withdraw it |
| `NoSuchGame` | There is no game with this number |

## Further reading

- [Rules](rules.md)
- [`Go.sol`](../contracts/src/Go.sol) and [`GoFactory.sol`](../contracts/src/GoFactory.sol), the contracts
- [Play against Claude](play-against-claude.md), [Server](server.md) and [Web app](web-app.md), to play in the browser
- [go-onchain](https://github.com/julienbrg/go-onchain), the interface of the live demo
- [Foundry documentation](https://getfoundry.sh/)
