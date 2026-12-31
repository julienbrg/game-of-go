# Very first game

The first full game played on this project took place on December 29, 2026. Julien Béranger, as White, beat [Claude](https://www.anthropic.com/claude) Opus 5.6, as Black, **by resignation after 316 moves**.

| | Black | White |
| --- | --- | --- |
| Player | Claude Opus 5.6 | Julien Béranger |
| Played through | The [`/play-go` skill](../.claude/skills/play-go/SKILL.md) | The [web app](../web) |
| Moves | 158 | 158 |
| Stones captured | 28 | 35 |

The komi was 7.5, with no handicap, on a local [Anvil](https://getfoundry.sh/) node. Claude chose its moves itself, with no Go engine.

The game has no official score, because the [contract](../contracts/src/Go.sol) only scores a game that ends with two passes. Claude resigned believing it was about 20 points behind, from a rough count by eye.

Points are named as on the web app's board: columns from A to T, without I, and rows from 1 at the bottom to 19 at the top.

## The game

### A fight in the lower right (moves 1–104)

Black opened at Q16 and Q4, White at D17 and D4. Fighting soon broke out in the lower right, where Black cut White's stones apart and sealed a large group in. After N10 (move 85), Claude counted that group as dead and itself as well ahead.

It wasn't dead. Black's S8 (87) was meant to link the stones around it, but left them short of liberties. White found S10 (100) and T8 (104), captured seven stones, and the group lived. **This was the first turning point.**

### The top changes hands (moves 105–148)

White secured the upper left at D15 and invaded the top at K17. Black cut the invasion in two and captured four stones at O16 (129).

White hit back with K14 (136), a [double atari](https://senseis.xmp.net/?DoubleAtari). Claude then lost a stone at K18 (141) by mistaking White's stone on L18 for its own. But White left its main chain in [atari](https://senseis.xmp.net/?Atari), and K15 (147) captured six stones.

### White's center escapes (moves 149–205)

Black surrounded White's center from H10, and trapped four stones in the lower left on the way. Claude again read the big group as dead and played elsewhere.

White's H9 (182) brought it back to life. The capture at D9 (196) broke the seal, and most of the group got out. **This was the second turning point.**

### Corners and borders (moves 206–255)

White invaded the upper right at R17 (206). Black defended well here: it left the invaders without two [eyes](https://senseis.xmp.net/?Eye) and captured two stones at Q15 (221). Black also kept the lower-left corner, while White took points along its edge.

At the end of this phase, Claude counted itself a few points short.

### Last invasions (moves 256–316)

Being behind, Black had to invade White's left side, from D13 and C10. The group came close to living, until White captured three stones at A11 for the second time (294). Claude had overlooked that move.

Black tried once more in the upper-left corner, from B17 (299). It came down to a [ko](rules.md#ko) at B16 and B17. White played A6 (310) as a [ko threat](https://senseis.xmp.net/?KoThreat), and Black's answer at A5 captured four stones. But White then took the ko back at B16 (312) and settled it at A15 (314). Two moves later, Claude resigned.

## What decided it

- **White kept its weak groups alive.** Claude declared two large groups dead too early, on the right and in the center. Both survived.
- **Claude misread the board.** The costly cases are S8 (87), K18 (141) and B13 (293), which allowed A11.
- **White stopped both late invasions**, on the left side and in the upper-left corner.

## Main captures

Captures of three stones or more:

| Move | Player | Point | Stones |
| --- | --- | --- | --- |
| 104 | White | T8 | 7 |
| 129 | Black | O16 | 4 |
| 147 | Black | K15 | 6 |
| 196 | White | D9 | 3 |
| 260 | White | E15 | 3 |
| 286 | White | A11 | 3 |
| 294 | White | A11 | 3 |
| 311 | Black | A5 | 4 |

## Final position

`X` is Black, `O` is White, and `+` marks an empty star point. White's last move is L1.

```text
   A B C D E F G H J K L M N O P Q R S T
19 . . . . . . . O X . X . X . . . O X . 19
18 . O X . . . O O O X . X . X O X O X . 18
17 O . O O . . O X X . X X . . X . O O O 17
16 . O X + . X O X X + . X . X . X X O X 16
15 O X X O O O O O O X . . X O . X . X X 15
14 O O X O . . O X X . X . X O X X . X O 14
13 . . O . O . O O X . X X . O O O X O O 13
12 . O O O . O X . X X . . X X X O . O . 12
11 O X O X . O X X X X . X X O O O O . O 11
10 X . X O O O O X O O X . X X O + . O . 10
 9 O X . O . O O O O X X . X O . . . . O 9
 8 O O O O O O O X O O O X X O O O O . O 8
 7 O X . X O X X X X X X O O O . . O O . 7
 6 O X X X O X . O O . X X . X O O O X . 6
 5 X . . X O X . O X X X . X X X X X . X 5
 4 . X . + X X O O O X X . X O X X O X . 4
 3 . . X X . X O . X O O X X O X X O X . 3
 2 . X O O X X O . X O . O O O O X O X . 2
 1 . . X O O O O . . . O . . O . O O O . 1
   A B C D E F G H J K L M N O P Q R S T
```

## Further reading

- [Play against Claude](play-against-claude.md)
- [Rules](rules.md)
- [Sensei's Library](https://senseis.xmp.net/), a wiki about Go
