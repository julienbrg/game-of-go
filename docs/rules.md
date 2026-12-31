# Rules

[Go](https://en.wikipedia.org/wiki/Go_(game)) is a game for two players, Black and White, who take turns placing stones to surround more of the board than the other. This page describes the rules that the [`Go` contract](../contracts/src/Go.sol) enforces. They are based on the [Tromp-Taylor rules](https://tromp.github.io/go.html), with some [differences](#differences-from-tromp-taylor).

To play a game, see [Play against Claude](play-against-claude.md), or [Get started](get-started.md) to use the contracts directly.

## Board and turns

The board has 19 by 19 lines. Stones go on the 361 points where the lines cross, and stay there unless they are captured. In the contract, a point is `(x, y)`, from `(0, 0)` in the upper left corner to `(18, 18)` in the lower right.

The web app names points the way Go players do: columns from A to T, without I, and rows from 1 at the bottom to 19 at the top. So `(3, 3)` is D16, and `(15, 3)` is Q16.

Black moves first, unless there is a [handicap](#komi-and-handicap). On their turn, a player either places a stone on an empty point or passes.

## Captures

Two points are adjacent if a line joins them directly, never diagonally. Adjacent stones of the same color form a group, which lives or dies as a whole. The empty points adjacent to a group are its liberties.

When a stone is placed:

1. The opponent's groups left without a liberty are captured: they are removed from the board.
2. The new stone's group must then have a liberty. If it has none, the move is suicide, which is forbidden.

A stone can therefore go where it has no liberty, as long as it captures something.

Captured stones aren't worth points in themselves: the score only counts what is on the board at the end.

## Ko

No move may recreate a position the board has already had, whoever played it. This is the [positional superko](https://senseis.xmp.net/?Superko) rule, and it includes the usual [ko](https://en.wikipedia.org/wiki/Ko_fight): you can't immediately take back a stone if that brings back the previous board.

The starting board counts as an earlier position. A pass is always allowed, since it changes nothing on the board.

## Komi and handicap

Whoever opens the game sets both, and joining the game accepts them.

**Komi** is added to White's score to make up for Black moving first. It goes from 0 to 50 points, in half-points. With a half-point in the komi, such as 7.5, there can't be a draw on points.

**Handicap** gives Black 2 to 9 stones at the start, and White then moves first. The stones have fixed places:

| Stones | Points |
| --- | --- |
| 2 | (15, 3), (3, 15) |
| 3 | The same, and (15, 15) |
| 4 | The same, and (3, 3) |
| 5 | The 4 corners, and the center (9, 9) |
| 6 | The 4 corners, (3, 9), (15, 9) |
| 7 | The same 6, and the center |
| 8 | The same 6, (9, 3), (9, 15) |
| 9 | The same 8, and the center |

White gets nothing in return other than the komi, which doesn't change by itself. Half a point is usual in a handicap game.

## Clock

Each move has a time limit, set when the game is opened, from 5 minutes to 30 days. It starts again on every turn, and unused time isn't kept.

Once it has run out, anyone can end the game, and the player who was waiting wins. Nothing happens until someone does, so a late move or pass still counts.

## End of play and scoring

Two passes in a row end play. The contract marks the stones it considers dead, removes them from the count, and proposes a score.

This is [area scoring](https://en.wikipedia.org/wiki/Rules_of_Go#Area_scoring). A player gets one point for:

- each of their stones on the board
- each empty point in a region that only touches their stones

A region that touches both colors counts for nobody, and so does an empty board. White adds the komi. The higher score wins, and equal scores are a draw.

The proposal becomes final when:

- both players accept it, or
- 24 hours have passed and anyone finalizes it

Until then, either player can [dispute](#disputes) it, even after accepting it and even once the 24 hours have passed.

### Dead stones

Dead stones are stones that couldn't escape capture if play went on. Players usually agree on them. Here the contract decides, by estimating how much each color influences each point with Bruno Bouzy's dilation and erosion method, from [computer Go](https://en.wikipedia.org/wiki/Computer_Go): a group that sits in the opponent's influence is marked dead.

It is an estimate, not a reading of the position. It can be wrong, for example in a [seki](https://en.wikipedia.org/wiki/Go_(game)#Seki_(mutual_life)), where neither player can capture the other without losing their own stones. Check the proposal before you accept it, and don't let the 24 hours go by if it is wrong.

### Disputes

Disputing rejects the proposal and resumes play. The player who disputes moves next, with a new clock.

There is only one dispute per game. The next time two passes in a row end play, the game is over at once: the board is scored as it stands, and no stone is removed. **After a dispute, capture every dead stone before you pass.** Any that remain count as alive.

## Other endings

- **Resignation.** Either player can resign until the game is over, even during scoring or on the opponent's turn. The opponent wins.
- **Agreement.** Either player can offer to cancel the game or to call it a draw, at any time until it is over. The game ends if the opponent accepts. An offer lapses on the next move, pass or dispute, and the player who made it can withdraw it.

Neither has a score.

## Differences from Tromp-Taylor

| | Here | Tromp-Taylor |
| --- | --- | --- |
| Suicide | Forbidden | Allowed |
| Dead stones | Marked by the contract. The players can't choose them, and the score can become final without their agreement | The board is scored as it stands. In an optional amendment, the players can agree on the points to empty |
| After a disagreement | The disputer moves next, and two more passes in a row end the game | In the amendment, turns keep alternating, and it takes four passes in a row to end the game without an agreement |
| Handicap | Fixed places | Consecutive moves that Black plays anywhere |
| Timeout, resignation, agreement | Can end the game | Not covered |

Komi isn't a difference: Tromp-Taylor allows it by prior agreement.

## Further reading

- [Tromp-Taylor rules](https://tromp.github.io/go.html)
- [Rules of Go](https://en.wikipedia.org/wiki/Rules_of_Go) on Wikipedia
- [Sensei's Library](https://senseis.xmp.net/), a wiki about Go
