// SPDX-License-Identifier: GPL-3.0
pragma solidity ^0.8.39;

import {Go} from "../src/Go.sol";
import {GoTestBase} from "./utils/GoTestBase.sol";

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

    // ---- Helpers ----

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
