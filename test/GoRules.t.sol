// SPDX-License-Identifier: GPL-3.0
pragma solidity ^0.8.39;

import {Go} from "../src/Go.sol";
import {GoTestBase} from "./utils/GoTestBase.sol";
import {ReferenceScoring} from "./utils/ReferenceScoring.sol";

contract GoRulesTest is GoTestBase {
    // ---- Seki ----

    // The chains right and left of (3,0) and (3,1) share those two liberties
    // and have no eyes: whoever plays there first is captured.
    function test_SekiWithoutEyesIsProposedAlive() public {
        Go go = _gameWith(_sekiWithoutEyes());
        _pass(go);
        _pass(go);

        _assertNoneProposedDead(go);
        // Black: 286 points. White: 73 points and komi. The 2 shared liberties
        // count for nobody.
        assertEq(go.proposedBlackScoreX2(), 572, "black score");
        assertEq(go.proposedWhiteScoreX2(), 161, "white score");
    }

    function test_SekiWithoutEyesCapturesWhoeverStarts() public {
        Go go = _gameWith(_sekiWithoutEyes());
        _play(go, 3, 0);
        _play(go, 3, 1);
        assertEq(go.capturedByWhite(), 8, "Black started");

        go = _gameWith(_sekiWithoutEyes());
        _pass(go);
        _play(go, 3, 0);
        _play(go, 3, 1);
        assertEq(go.capturedByBlack(), 7, "White started");
    }

    // The chains around the eyes (0,0) and (4,0) share the liberty (2,0).
    function test_SekiWithOneEyeEachIsProposedAlive() public {
        Go go = _gameWith(_sekiWithOneEyeEach());
        _pass(go);
        _pass(go);

        _assertNoneProposedDead(go);
        // Black: 303 points. White: 57 points and komi. The shared liberty
        // counts for nobody.
        assertEq(go.proposedBlackScoreX2(), 606, "black score");
        assertEq(go.proposedWhiteScoreX2(), 129, "white score");
    }

    function test_SekiWithOneEyeEachCapturesWhoeverStarts() public {
        Go go = _gameWith(_sekiWithOneEyeEach());
        _play(go, 2, 0);
        _play(go, 0, 0);
        assertEq(go.capturedByWhite(), 5, "Black started");

        go = _gameWith(_sekiWithOneEyeEach());
        _pass(go);
        _play(go, 2, 0);
        _play(go, 4, 0);
        assertEq(go.capturedByBlack(), 6, "White started");
    }

    // The verdict marks White's thin chain dead although it lives in seki.
    // White disputes, neither side can attack, and the board is scored as is.
    function test_MisjudgedSekiSettledThroughDispute() public {
        Go go = _gameWith(_misjudgedSeki());
        _pass(go);
        _pass(go);

        for (uint256 y; y < 3; y++) {
            assertTrue(go.proposedDead(4, y), "white chain proposed dead");
        }
        assertEq(go.proposedBlackScoreX2(), 588, "proposed black score");
        assertEq(go.proposedWhiteScoreX2(), 149, "proposed white score");

        vm.prank(white);
        go.disputeScore();
        _pass(go);
        _pass(go);

        assertEq(uint256(go.phase()), uint256(Go.Phase.Finished), "scored as is");
        for (uint256 y; y < 3; y++) {
            assertEq(go.stateAt(4, y), WHITE, "white chain still on the board");
        }
        assertEq(go.blackScoreX2(), 578, "final black score");
        assertEq(go.whiteScoreX2(), 155, "final white score");
    }

    function test_AttackingDisputedSekiFails() public {
        Go go = _gameWith(_misjudgedSeki());
        _pass(go);
        _pass(go);
        vm.prank(white);
        go.disputeScore();

        _pass(go);
        _play(go, 3, 0);
        _play(go, 3, 1);
        assertEq(go.capturedByWhite(), 8, "attacking chain captured");
        assertEq(go.stateAt(4, 0), WHITE, "disputed chain alive");
    }

    // ---- Crowded board ----

    function test_CrowdedBoardPlayedThroughToMutualAcceptance() public {
        Go go = _playCrowdedGame(1);
        (uint256[2] memory mask, uint256 blackArea, uint256 whiteArea) = new ReferenceScoring().verdict(_board(go));
        assertEq(go.proposedBlackScoreX2(), int256(blackArea * 2), "proposed black score");
        assertEq(go.proposedWhiteScoreX2(), int256(whiteArea * 2 + go.KOMI_X2()), "proposed white score");

        vm.prank(black);
        go.acceptScore();
        vm.prank(white);
        go.acceptScore();

        assertEq(uint256(go.phase()), uint256(Go.Phase.Finished));
        assertEq(go.blackScoreX2(), int256(blackArea * 2), "final black score");
        assertEq(go.whiteScoreX2(), int256(whiteArea * 2 + go.KOMI_X2()), "final white score");
        for (uint256 p; p < BOARD_SIZE; p++) {
            if ((mask[p >> 8] >> (p & 255)) & 1 == 1) {
                assertEq(go.stateAt(p % WIDTH, p / WIDTH), EMPTY, "dead stone removed");
            }
        }
    }

    function test_CrowdedBoardPlayedThroughToDispute() public {
        Go go = _playCrowdedGame(2);
        uint256[3] memory b = _board(go);
        (uint256 blackArea, uint256 whiteArea) = _area(b);

        vm.prank(black);
        go.disputeScore();
        _pass(go);
        _pass(go);

        assertEq(uint256(go.phase()), uint256(Go.Phase.Finished));
        assertEq(abi.encode(_board(go)), abi.encode(b), "no stone removed");
        assertEq(go.blackScoreX2(), int256(blackArea * 2), "final black score");
        assertEq(go.whiteScoreX2(), int256(whiteArea * 2 + go.KOMI_X2()), "final white score");
    }

    // ---- Invariants ----

    function testFuzz_NoGroupWithoutLibertiesAfterAMove(uint256 seed, uint256 density) public {
        Go go = _gameWith(_soundBoard(seed, bound(density, 0, 95)));
        for (uint256 i; i < 20; i++) {
            uint256 p = uint256(keccak256(abi.encode(seed, "move", i))) % BOARD_SIZE;
            (bool played,) = _tryPlay(go, p);
            if (played) _assertAllGroupsHaveLiberties(_board(go));
            else _pass(go);
            if (go.phase() != Go.Phase.Playing) break;
        }
    }

    // Points next to the last move are where kos and suicides happen.
    function testFuzz_IsLegalMoveAgreesWithPlay(uint256 seed, uint256 density) public {
        Go go = _gameWith(_soundBoard(seed, bound(density, 0, 95)));
        for (uint256 i; i < 20; i++) {
            uint256 p = uint256(keccak256(abi.encode(seed, "move", i))) % BOARD_SIZE;
            _assertLegalityAgrees(go, p % WIDTH, p / WIDTH);
            (bool played,) = _tryPlay(go, p);
            if (!played) continue;
            _assertLegalityAgrees(go, p % WIDTH, p / WIDTH);
            if (p % WIDTH > 0) _assertLegalityAgrees(go, p % WIDTH - 1, p / WIDTH);
            if (p >= WIDTH) _assertLegalityAgrees(go, p % WIDTH, p / WIDTH - 1);
            _assertLegalityAgrees(go, p % WIDTH + 1, p / WIDTH);
            _assertLegalityAgrees(go, p % WIDTH, p / WIDTH + 1);
        }
    }

    function testFuzz_IsLegalMoveAgreesWithPlayOffBoard(uint256 x, uint256 y) public {
        Go go = _gameWith(_soundBoard(x ^ y, 50));
        _assertLegalityAgrees(go, x, y);
        _assertLegalityAgrees(go, x, y % WIDTH);
        _assertLegalityAgrees(go, x % WIDTH, y);
    }

    function test_IsLegalMoveAgreesWithPlayOnKo() public {
        string[19] memory rows;
        rows[0] = ".XO................";
        rows[1] = "X..O...............";
        rows[2] = ".XO................";
        Go go = _gameWith(_parse(_repeatFrom(rows, 3, "...................")));

        _pass(go);
        _play(go, 1, 1);
        _play(go, 2, 1);
        assertEq(go.capturedByBlack(), 1, "ko taken");

        vm.prank(white);
        vm.expectRevert(Go.KoViolation.selector);
        go.play(1, 1);
        assertFalse(go.isLegalMove(1, 1), "retaking the ko at once");
    }

    function test_IsLegalMoveAgreesWithPlayOutsideOfPlay() public {
        Go go = _gameWith(_sekiWithoutEyes());
        _pass(go);
        _pass(go);
        _assertLegalityAgrees(go, 10, 10);

        vm.prank(black);
        go.resign();
        _assertLegalityAgrees(go, 10, 10);
    }

    // ---- Helpers ----

    /// @dev Plays until the board is full but for eyes and both players pass.
    function _playCrowdedGame(uint256 seed) internal returns (Go go) {
        go = new Go(black, white, MOVE_TIME_LIMIT);
        _playUntilFull(go, seed);
        assertEq(uint256(go.phase()), uint256(Go.Phase.Scoring));

        uint256[3] memory b = _board(go);
        uint256 stones;
        for (uint256 p; p < BOARD_SIZE; p++) {
            if (_at(b, p) != EMPTY) stones++;
        }
        assertGt(stones, 270, "crowded");
        _assertAllGroupsHaveLiberties(b);
    }

    /// @dev Areas of each color, found by spreading the colors over the empty
    ///      points until nothing changes.
    function _area(uint256[3] memory b) internal pure returns (uint256 blackArea, uint256 whiteArea) {
        uint256[361] memory reached;
        bool changed = true;
        while (changed) {
            changed = false;
            for (uint256 p; p < BOARD_SIZE; p++) {
                uint256 colors = _at(b, p);
                if (colors == EMPTY) {
                    colors = reached[p];
                    if (p % WIDTH > 0) colors |= reached[p - 1];
                    if (p % WIDTH < WIDTH - 1) colors |= reached[p + 1];
                    if (p >= WIDTH) colors |= reached[p - WIDTH];
                    if (p + WIDTH < BOARD_SIZE) colors |= reached[p + WIDTH];
                }
                if (colors != reached[p]) {
                    reached[p] = colors;
                    changed = true;
                }
            }
        }
        for (uint256 p; p < BOARD_SIZE; p++) {
            if (reached[p] == BLACK) blackArea++;
            else if (reached[p] == WHITE) whiteArea++;
        }
    }

    /// @dev Checks isLegalMove() against play(), then undoes the move.
    function _assertLegalityAgrees(Go go, uint256 x, uint256 y) internal {
        bool legal = go.isLegalMove(x, y);
        uint256 snapshot = vm.snapshotState();
        vm.prank(go.turn());
        (bool played,) = address(go).call(abi.encodeCall(go.play, (x, y)));
        vm.revertToStateAndDelete(snapshot);
        assertEq(legal, played, "isLegalMove agrees with play");
    }

    /// @dev Random stones, without the groups that have no liberties.
    function _soundBoard(uint256 seed, uint256 density) internal pure returns (uint256[3] memory b) {
        b = _scattered(seed, density);
        bool[361] memory alive = _withLiberties(b);
        for (uint256 p; p < BOARD_SIZE; p++) {
            if (!alive[p]) _put(b, p, EMPTY);
        }
    }

    function _assertAllGroupsHaveLiberties(uint256[3] memory b) internal pure {
        bool[361] memory alive = _withLiberties(b);
        for (uint256 p; p < BOARD_SIZE; p++) {
            assertTrue(alive[p], "group without liberties");
        }
    }

    /// @dev Flags the empty points and the stones whose group has a liberty, by
    ///      spreading from the empty points to the stones until nothing changes.
    function _withLiberties(uint256[3] memory b) internal pure returns (bool[361] memory alive) {
        uint256[361] memory cells;
        for (uint256 p; p < BOARD_SIZE; p++) {
            cells[p] = _at(b, p);
            alive[p] = cells[p] == EMPTY;
        }
        bool changed = true;
        while (changed) {
            changed = false;
            for (uint256 i; i < 2 * BOARD_SIZE; i++) {
                uint256 p = i < BOARD_SIZE ? i : 2 * BOARD_SIZE - 1 - i;
                if (alive[p]) continue;
                if (
                    (p % WIDTH > 0 && _reaches(cells, alive, p - 1, p))
                        || (p % WIDTH < WIDTH - 1 && _reaches(cells, alive, p + 1, p))
                        || (p >= WIDTH && _reaches(cells, alive, p - WIDTH, p))
                        || (p + WIDTH < BOARD_SIZE && _reaches(cells, alive, p + WIDTH, p))
                ) {
                    alive[p] = true;
                    changed = true;
                }
            }
        }
    }

    function _reaches(uint256[361] memory cells, bool[361] memory alive, uint256 from, uint256 to)
        internal
        pure
        returns (bool)
    {
        return alive[from] && (cells[from] == EMPTY || cells[from] == cells[to]);
    }

    function _assertNoneProposedDead(Go go) internal view {
        for (uint256 p; p < BOARD_SIZE; p++) {
            assertFalse(go.proposedDead(p % WIDTH, p / WIDTH), "stone proposed dead");
        }
    }

    function _sekiWithoutEyes() internal pure returns (uint256[3] memory) {
        string[19] memory rows;
        rows[0] = "OXX.OOX............";
        rows[1] = "OXX.OOX............";
        rows[2] = "OXXXOOX............";
        rows[3] = "OOOOXXX............";
        return _parse(_repeatFrom(rows, 4, "...OX.............."));
    }

    function _sekiWithOneEyeEach() internal pure returns (uint256[3] memory) {
        string[19] memory rows;
        rows[0] = ".X.O.OX............";
        rows[1] = "XXXOOOX............";
        rows[2] = "OOOXXXX............";
        return _parse(_repeatFrom(rows, 3, "..OX..............."));
    }

    function _misjudgedSeki() internal pure returns (uint256[3] memory) {
        string[19] memory rows;
        rows[0] = "OXX.OX.............";
        rows[1] = "OXX.OX.............";
        rows[2] = "OXXXOX.............";
        rows[3] = "OOOOXX.............";
        return _parse(_repeatFrom(rows, 4, "...OX.............."));
    }

    function _repeatFrom(string[19] memory rows, uint256 start, string memory row)
        internal
        pure
        returns (string[19] memory)
    {
        for (uint256 y = start; y < WIDTH; y++) {
            rows[y] = row;
        }
        return rows;
    }
}
