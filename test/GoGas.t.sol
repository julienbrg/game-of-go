// SPDX-License-Identifier: GPL-3.0
pragma solidity ^0.8.39;

import {console2} from "forge-std/Test.sol";
import {Go} from "../src/Go.sol";
import {GoTestBase} from "./utils/GoTestBase.sol";

/**
 * @notice Gas ceilings, set just above the most expensive boards found by
 *         scanning positions and hill climbing, and well under the 16,777,216 gas
 *         cap per transaction of Ethereum mainnet and Sepolia.
 *
 *         The cost of a move is dominated by the flood fills looking for a
 *         liberty: one for each opposing neighbor of the played point. The
 *         worst boards are a single chain covering nearly everything, met on
 *         several sides, whose only liberty is found last.
 */
contract GoGasTest is GoTestBase {
    uint256 constant PLAY_GAS_CEILING = 2_500_000;
    /// @dev A rejected move can meet the same chain on all four sides
    uint256 constant REJECTED_PLAY_GAS_CEILING = 3_000_000;

    // ---- Moves ----

    function test_PlayGasOnHugeChainMetOnThreeSides() public {
        uint256[3] memory b = _filledWith(WHITE);
        _put(b, _point(17, 17), EMPTY);
        _put(b, _point(18, 17), EMPTY);
        _put(b, _point(18, 16), BLACK);
        _assertPlayUnderCeiling("huge chain met on three sides", b, _point(17, 17));
    }

    function test_PlayGasOnWholeBoardCapture() public {
        uint256[3] memory b = _filledWith(WHITE);
        _put(b, _point(9, 9), EMPTY);
        Go go = _assertPlayUnderCeiling("whole board capture", b, _point(9, 9));
        assertEq(go.capturedByBlack(), 360, "whole board captured");
    }

    // Four black walls, each with a liberty in its corner, split White in four
    // chains whose last liberty is the center.
    function test_PlayGasOnFourChainCapture() public {
        uint256[3] memory b = _filledWith(WHITE);
        _put(b, _point(9, 9), EMPTY);
        for (uint256 side; side < 4; side++) {
            _put(b, _rotated(0, 0, side), EMPTY);
            _put(b, _rotated(0, 1, side), BLACK);
            for (uint256 i = 1; i < 9; i++) {
                _put(b, _rotated(i, i, side), BLACK);
                _put(b, _rotated(i, i - 1, side), BLACK);
            }
        }
        Go go = _assertPlayUnderCeiling("four chain capture", b, _point(9, 9));
        assertEq(go.capturedByBlack(), 288, "four chains captured");
    }

    // A white chain one stone wide runs back and forth across the board,
    // between black chains with an eye each.
    function test_PlayGasOnSnakingChainCapture() public {
        uint256[3] memory b = _filledWith(BLACK);
        for (uint256 y; y < WIDTH; y += 4) {
            for (uint256 x; x < WIDTH; x++) {
                _put(b, _point(x, y), WHITE);
            }
            if (y == 16) break;
            uint256 end = y % 8 == 0 ? WIDTH - 1 : 0;
            for (uint256 i = 1; i < 4; i++) {
                _put(b, _point(end, y + i), WHITE);
            }
            _put(b, _point(9, y + 2), EMPTY);
        }
        _put(b, _point(9, 18), EMPTY);
        _put(b, _point(0, 0), EMPTY);
        Go go = _assertPlayUnderCeiling("snaking chain capture", b, _point(0, 0));
        assertEq(go.capturedByBlack(), 106, "snaking chain captured");
    }

    function test_RejectedPlayGasOnHugeChainMetOnFourSides() public {
        uint256[3] memory b = _filledWith(WHITE);
        _put(b, _point(17, 16), EMPTY);
        _put(b, _point(18, 18), EMPTY);
        Go go = _gameWith(b);

        (bool played, uint256 gasUsed) = _tryPlay(go, _point(17, 16));
        console2.log("huge chain met on four sides", gasUsed);
        assertFalse(played, "suicide");
        assertLt(gasUsed, REJECTED_PLAY_GAS_CEILING);
    }

    function test_PlayGasInCrowdedGames() public {
        for (uint256 seed; seed < 3; seed++) {
            Go go = new Go(black, white, MOVE_TIME_LIMIT);
            uint256 maxGas = _playUntilFull(go, seed);
            console2.log("crowded game: moves, highest gas", go.moveCount(), maxGas);
            assertLt(maxGas, PLAY_GAS_CEILING);
        }
    }

    // ---- Scoring pass ----

    // Many small chains and few empty points: the chains are walked several
    // times and enough of them are ambiguous to need a second influence map.
    function test_ScoringGasOnWorstBoardFound() public {
        uint256 gasUsed = _secondPassGas(_gameWith(_worstScoringBoard()));
        console2.log("scoring pass", gasUsed);
        assertLt(gasUsed, SCORING_GAS_CEILING);
    }

    function test_AsIsScoringGasAfterDispute() public {
        Go go = _gameWith(_worstScoringBoard());
        _pass(go);
        _pass(go);
        vm.prank(black);
        go.disputeScore();

        uint256 gasUsed = _secondPassGas(go);
        console2.log("scoring pass after a dispute", gasUsed);
        assertEq(uint256(go.phase()), uint256(Go.Phase.Finished));
        assertLt(gasUsed, SCORING_GAS_CEILING);
    }

    // ---- Helpers ----

    function _assertPlayUnderCeiling(string memory name, uint256[3] memory b, uint256 p) internal returns (Go go) {
        go = _gameWith(b);
        (bool played, uint256 gasUsed) = _tryPlay(go, p);
        console2.log(name, gasUsed);
        assertTrue(played, "legal move");
        assertLt(gasUsed, PLAY_GAS_CEILING);
    }

    function _filledWith(uint256 color) internal pure returns (uint256[3] memory b) {
        for (uint256 p; p < BOARD_SIZE; p++) {
            _put(b, p, color);
        }
    }

    function _point(uint256 x, uint256 y) internal pure returns (uint256) {
        return y * WIDTH + x;
    }

    /// @dev The point (x, y) after `turns` quarter turns of the board.
    function _rotated(uint256 x, uint256 y, uint256 turns) internal pure returns (uint256) {
        for (uint256 i; i < turns; i++) {
            (x, y) = (WIDTH - 1 - y, x);
        }
        return _point(x, y);
    }

    function _worstScoringBoard() internal pure returns (uint256[3] memory) {
        string[19] memory rows;
        rows[0] = "XOXO.OXOXOXOXXOOXOX";
        rows[1] = "OXOXOXXXO.OXX.OXOXO";
        rows[2] = "XOXOXOXOXOXOXOXXOO.";
        rows[3] = ".XOXOXOXOXOXOXOOOXO";
        rows[4] = "XOXOXOXOXOXOXOXOXOX";
        rows[5] = "OXOXOXOXOXOXOXOXOXO";
        rows[6] = "XOXOXOXOXOXOOXOOXOX";
        rows[7] = "XXOXOXOXOXOXOXOXOXX";
        rows[8] = "XOXOXOXOXOXXXOXOXO.";
        rows[9] = "OXOXOXOXOXOXOXOXOXX";
        rows[10] = "XOXOXOXOXOXOXXOOXO.";
        rows[11] = "OXOXOXOXOXOXOOOXO.O";
        rows[12] = "XOXOXXXOXOXOXOXOXOX";
        rows[13] = "O.OXOXOXOXOXOXOXOXO";
        rows[14] = "XOXOXOXOXOXOXOXOXOX";
        rows[15] = "OXOXOXXXOXOXXXOXXXO";
        rows[16] = "X.XOXOXOXOXOXOXOXO.";
        rows[17] = "OXO.OXOXOXOXOXOXOXO";
        rows[18] = "XOXOXOXO.OXOXO.OXOX";
        return _parse(rows);
    }
}
