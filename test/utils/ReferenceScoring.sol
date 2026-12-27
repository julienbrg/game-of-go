// SPDX-License-Identifier: GPL-3.0
pragma solidity ^0.8.39;

/**
 * @title ReferenceScoring
 * @notice The scoring code of `Go` as first released, before its gas was
 *         optimized. Tests compare the verdicts of `Go` against it, so it must
 *         only change if the scoring rules themselves do.
 */
contract ReferenceScoring {
    uint256 private constant WIDTH = 19;
    uint256 private constant BOARD_SIZE = WIDTH * WIDTH;

    int256 private constant INFLUENCE_SEED = 32;
    uint256 private constant DILATIONS = 5;
    uint256 private constant EROSIONS = 21;

    uint8 private constant EMPTY = 0;
    uint8 private constant BLACK = 1;
    uint8 private constant WHITE = 2;

    /// @notice Dead stones of a packed board, and the areas once they are removed
    function verdict(uint256[3] memory b)
        external
        pure
        returns (uint256[2] memory mask, uint256 blackArea, uint256 whiteArea)
    {
        (mask,) = _findDeadStones(b);
        _removeMasked(b, mask);
        (blackArea, whiteArea) = _scoreArea(b);
    }

    /**
     * @dev Area scoring: each player's area is their stones plus every empty
     *      region whose border consists solely of their stones.
     */
    function _scoreArea(uint256[3] memory b) private pure returns (uint256 blackArea, uint256 whiteArea) {
        bool[BOARD_SIZE] memory visited;
        uint256[BOARD_SIZE] memory stack;

        for (uint256 p; p < BOARD_SIZE; p++) {
            uint8 s = _get(b, p);
            if (s == BLACK) {
                blackArea++;
                continue;
            }
            if (s == WHITE) {
                whiteArea++;
                continue;
            }
            if (visited[p]) continue;

            (uint256 regionSize, uint256 borders) = _fillEmptyRegion(b, visited, stack, p);

            if (borders == 1) {
                blackArea += regionSize;
            } else if (borders == 2) {
                whiteArea += regionSize;
            }
        }
    }

    /**
     * @dev Flood-fills the empty region containing `start`. Returns region
     *      size and a bitmask of bordering colors (bit 0 Black, bit 1 White).
     */
    function _fillEmptyRegion(
        uint256[3] memory b,
        bool[BOARD_SIZE] memory visited,
        uint256[BOARD_SIZE] memory stack,
        uint256 start
    ) private pure returns (uint256 regionSize, uint256 borders) {
        uint256 top;
        stack[top++] = start;
        visited[start] = true;

        while (top > 0) {
            uint256 cur = stack[--top];
            regionSize++;
            (uint256[4] memory nb, uint256 nCount) = _neighbors(cur);
            for (uint256 i; i < nCount; i++) {
                uint256 n = nb[i];
                uint8 ns = _get(b, n);
                if (ns == EMPTY) {
                    if (!visited[n]) {
                        visited[n] = true;
                        stack[top++] = n;
                    }
                } else {
                    borders |= ns;
                }
            }
        }
    }

    /**
     * @dev Finds chains to mark dead, in two passes:
     *      Pass 1 computes an influence map with every stone seeded. Chains
     *      whose summed influence carries the opponent's sign are dead;
     *      chains whose sum is exactly zero are ambiguous (a dead stone
     *      neutralizes the influence field around itself, which can pin its
     *      own verdict at zero).
     *      Pass 2 recomputes influence with the dead and ambiguous chains
     *      unseeded, then asks of each ambiguous chain: if these stones
     *      vanished, whose area would this be? Opponent-signed means dead;
     *      zero or own-signed means the chain stays alive (the safe default).
     */
    function _findDeadStones(uint256[3] memory b) private pure returns (uint256[2] memory mask, uint256 removedCount) {
        uint256[3] memory b0 = [b[0], b[1], b[2]];
        uint256[2] memory uncertain;

        removedCount = _classifyPass(b0, mask, uncertain);

        if (uncertain[0] == 0 && uncertain[1] == 0) {
            return (mask, removedCount);
        }

        uint256[3] memory b1 = [b0[0], b0[1], b0[2]];
        _removeMasked(b1, mask);
        _removeMasked(b1, uncertain);

        int256[361] memory infl2 = _influence(b1);
        removedCount += _resolveUncertain(b0, infl2, mask, uncertain);
    }

    /// @dev Pass 1: marks strictly opponent-signed chains dead in `mask` and
    ///      zero-sum chains in `uncertain`. Returns stones marked dead.
    function _classifyPass(uint256[3] memory b0, uint256[2] memory mask, uint256[2] memory uncertain)
        private
        pure
        returns (uint256 removedCount)
    {
        int256[361] memory infl = _influence(b0);
        bool[BOARD_SIZE] memory visited;
        uint256[BOARD_SIZE] memory stack;

        for (uint256 p; p < BOARD_SIZE; p++) {
            uint8 s = _get(b0, p);
            if (s == EMPTY || visited[p]) continue;

            int256 sum = _chainInfluence(b0, infl, visited, stack, p);

            if ((s == BLACK && sum < 0) || (s == WHITE && sum > 0)) {
                removedCount += _markChain(b0, mask, p);
            } else if (sum == 0) {
                _markChain(b0, uncertain, p);
            }
        }
    }

    /// @dev Pass 2: resolves ambiguous chains against the reseeded field.
    function _resolveUncertain(
        uint256[3] memory b0,
        int256[361] memory infl2,
        uint256[2] memory mask,
        uint256[2] memory uncertain
    ) private pure returns (uint256 removedCount) {
        bool[BOARD_SIZE] memory visited;
        uint256[BOARD_SIZE] memory stack;

        for (uint256 p; p < BOARD_SIZE; p++) {
            if ((uncertain[p >> 8] >> (p & 255)) & 1 == 0 || visited[p]) {
                continue;
            }

            uint8 s = _get(b0, p);
            int256 sum = _chainInfluence(b0, infl2, visited, stack, p);

            if ((s == BLACK && sum < 0) || (s == WHITE && sum > 0)) {
                removedCount += _markChain(b0, mask, p);
            }
        }
    }

    /// @dev Flood-fills the chain containing `start` and sums its influence.
    function _chainInfluence(
        uint256[3] memory work,
        int256[361] memory infl,
        bool[BOARD_SIZE] memory visited,
        uint256[BOARD_SIZE] memory stack,
        uint256 start
    ) private pure returns (int256 sum) {
        uint8 color = _get(work, start);
        uint256 top;
        stack[top++] = start;
        visited[start] = true;

        while (top > 0) {
            uint256 cur = stack[--top];
            sum += infl[cur];
            (uint256[4] memory nb, uint256 nCount) = _neighbors(cur);
            for (uint256 i; i < nCount; i++) {
                uint256 q = nb[i];
                if (!visited[q] && _get(work, q) == color) {
                    visited[q] = true;
                    stack[top++] = q;
                }
            }
        }
    }

    /// @dev Sets the bit of every stone in the chain containing `start` in
    ///      `target`, without modifying the board. Returns the chain size.
    function _markChain(uint256[3] memory b, uint256[2] memory target, uint256 start) private pure returns (uint256 n) {
        uint8 color = _get(b, start);
        bool[BOARD_SIZE] memory visited;
        uint256[BOARD_SIZE] memory stack;
        uint256 top;

        stack[top++] = start;
        visited[start] = true;

        while (top > 0) {
            uint256 cur = stack[--top];
            target[cur >> 8] |= (uint256(1) << (cur & 255));
            n++;
            (uint256[4] memory nb, uint256 nCount) = _neighbors(cur);
            for (uint256 i; i < nCount; i++) {
                uint256 q = nb[i];
                if (!visited[q] && _get(b, q) == color) {
                    visited[q] = true;
                    stack[top++] = q;
                }
            }
        }
    }

    /**
     * @dev Bouzy 5/21 influence map. Black stones seed +INFLUENCE_SEED,
     *      White stones -INFLUENCE_SEED. Five dilations spread influence
     *      into uncontested space; twenty-one erosions shrink it back so
     *      only solidly-held area keeps a sign. Erosion may cross zero, so
     *      stones deep in enemy area end with the enemy's sign. Neighbor
     *      access is inlined because this function runs 26 sweeps over 361
     *      points and per-point allocations dominate the gas cost otherwise.
     */
    function _influence(uint256[3] memory b) private pure returns (int256[361] memory) {
        int256[361] memory cur;
        int256[361] memory nxt;

        for (uint256 p; p < BOARD_SIZE; p++) {
            uint8 s = _get(b, p);
            if (s == BLACK) cur[p] = INFLUENCE_SEED;
            else if (s == WHITE) cur[p] = -INFLUENCE_SEED;
        }

        for (uint256 it; it < DILATIONS; it++) {
            for (uint256 p; p < BOARD_SIZE; p++) {
                unchecked {
                    int256 v = cur[p];
                    uint256 pos;
                    uint256 neg;
                    int256 nv;
                    uint256 x = p % WIDTH;
                    if (x > 0) {
                        nv = cur[p - 1];
                        if (nv > 0) pos++;
                        else if (nv < 0) neg++;
                    }
                    if (x + 1 < WIDTH) {
                        nv = cur[p + 1];
                        if (nv > 0) pos++;
                        else if (nv < 0) neg++;
                    }
                    if (p >= WIDTH) {
                        nv = cur[p - WIDTH];
                        if (nv > 0) pos++;
                        else if (nv < 0) neg++;
                    }
                    if (p + WIDTH < BOARD_SIZE) {
                        nv = cur[p + WIDTH];
                        if (nv > 0) pos++;
                        else if (nv < 0) neg++;
                    }
                    if (v >= 0 && neg == 0) nxt[p] = v + int256(pos);
                    else if (v <= 0 && pos == 0) nxt[p] = v - int256(neg);
                    else nxt[p] = v;
                }
            }
            (cur, nxt) = (nxt, cur);
        }

        for (uint256 it; it < EROSIONS; it++) {
            for (uint256 p; p < BOARD_SIZE; p++) {
                unchecked {
                    int256 v = cur[p];
                    if (v == 0) {
                        nxt[p] = 0;
                        continue;
                    }
                    uint256 cnt;
                    uint256 x = p % WIDTH;
                    if (v > 0) {
                        if (x > 0 && cur[p - 1] <= 0) cnt++;
                        if (x + 1 < WIDTH && cur[p + 1] <= 0) cnt++;
                        if (p >= WIDTH && cur[p - WIDTH] <= 0) cnt++;
                        if (p + WIDTH < BOARD_SIZE && cur[p + WIDTH] <= 0) {
                            cnt++;
                        }
                        nxt[p] = v - int256(cnt);
                    } else {
                        if (x > 0 && cur[p - 1] >= 0) cnt++;
                        if (x + 1 < WIDTH && cur[p + 1] >= 0) cnt++;
                        if (p >= WIDTH && cur[p - WIDTH] >= 0) cnt++;
                        if (p + WIDTH < BOARD_SIZE && cur[p + WIDTH] >= 0) {
                            cnt++;
                        }
                        nxt[p] = v + int256(cnt);
                    }
                }
            }
            (cur, nxt) = (nxt, cur);
        }

        return cur;
    }

    /// @dev Clears every stone whose bit is set in `mask` from the board copy.
    function _removeMasked(uint256[3] memory b, uint256[2] memory mask) private pure {
        for (uint256 p; p < BOARD_SIZE; p++) {
            if ((mask[p >> 8] >> (p & 255)) & 1 == 1) {
                _set(b, p, EMPTY);
            }
        }
    }

    /// @dev Up to four orthogonal neighbors of `pos`.
    function _neighbors(uint256 pos) private pure returns (uint256[4] memory n, uint256 count) {
        uint256 x = pos % WIDTH;
        if (x > 0) n[count++] = pos - 1;
        if (x + 1 < WIDTH) n[count++] = pos + 1;
        if (pos >= WIDTH) n[count++] = pos - WIDTH;
        if (pos + WIDTH < BOARD_SIZE) n[count++] = pos + WIDTH;
    }

    /// @dev Reads the 2-bit state of intersection `pos` from a packed board.
    function _get(uint256[3] memory b, uint256 pos) private pure returns (uint8) {
        return uint8((b[pos >> 7] >> ((pos & 127) << 1)) & 3);
    }

    /// @dev Writes the 2-bit state of intersection `pos` into a packed board.
    function _set(uint256[3] memory b, uint256 pos, uint8 state) private pure {
        uint256 word = pos >> 7;
        uint256 shift = (pos & 127) << 1;
        b[word] = (b[word] & ~(uint256(3) << shift)) | (uint256(state) << shift);
    }
}
