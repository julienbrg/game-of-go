// SPDX-License-Identifier: GPL-3.0
pragma solidity ^0.8.39;

import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {Test, console2} from "forge-std/Test.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {Go} from "../src/Go.sol";

contract GoTest is Test {
    uint256 constant MOVE_TIME_LIMIT = 3 days;
    uint256 constant KOMI_X2 = 15;
    uint256 constant SEEN_POSITIONS_SLOT = 18;

    address black;
    address white;
    address stranger;
    Go implementation;

    function setUp() public {
        black = makeAddr("black");
        white = makeAddr("white");
        stranger = makeAddr("stranger");
        implementation = new Go();
    }

    function _deploy() internal returns (Go) {
        return _deployWith(MOVE_TIME_LIMIT, KOMI_X2);
    }

    function _deployWith(uint256 moveTimeLimit, uint256 komiX2) internal returns (Go go) {
        go = _clone();
        go.initialize(black, white, _options(moveTimeLimit, komiX2, 0));
    }

    function _deployWithHandicap(uint256 handicap) internal returns (Go go) {
        go = _clone();
        go.initialize(black, white, _options(MOVE_TIME_LIMIT, KOMI_X2, handicap));
    }

    function _clone() internal returns (Go) {
        return Go(Clones.clone(address(implementation)));
    }

    function _options(uint256 moveTimeLimit, uint256 komiX2, uint256 handicap)
        internal
        pure
        returns (Go.Options memory)
    {
        return Go.Options({moveTimeLimit: moveTimeLimit, komiX2: komiX2, handicap: handicap});
    }

    function _expectInvalidOptions(Go.Options memory options, string memory reason) internal {
        vm.expectRevert(bytes(reason));
        implementation.checkOptions(options);

        Go go = _clone();
        vm.expectRevert(bytes(reason));
        go.initialize(black, white, options);
    }

    function _play(Go go, address player, uint256 x, uint256 y) internal {
        vm.prank(player);
        go.play(x, y);
    }

    function _pass(Go go, address player) internal {
        vm.prank(player);
        go.pass();
    }

    function _accept(Go go, address player) internal {
        vm.prank(player);
        go.acceptScore();
    }

    function _expectGameEnded(Go go, Go.Result result, Go.EndReason reason, int256 blackX2, int256 whiteX2) internal {
        vm.expectEmit(address(go));
        emit Go.GameEnded(result, reason, blackX2, whiteX2);
    }

    function _assertEnded(Go go, Go.Result result, Go.EndReason reason) internal view {
        Go.GameState memory state = go.getGameState();
        assertEq(uint256(state.currentPhase), uint256(Go.Phase.Finished), "game finished");
        assertEq(uint256(state.finalResult), uint256(result), "result in game state");
        assertEq(uint256(state.reason), uint256(reason), "end reason in game state");
        assertEq(uint256(go.endReason()), uint256(reason), "end reason");
    }

    // Shared endgame position:
    //   Black seals the top-left 2x2 pocket: (2,0)(2,1)(2,2)(1,2)(0,2), plus (9,9)
    //   White seals the bottom-right 2x2 pocket: (16,18)(16,17)(16,16)(17,16)(18,16)
    //   plus a DEAD white stone at (1,1) inside Black's pocket
    function _placeAlternating(Go go) internal {
        uint256[2][6] memory b = [
            [uint256(2), uint256(0)],
            [uint256(2), uint256(1)],
            [uint256(2), uint256(2)],
            [uint256(1), uint256(2)],
            [uint256(0), uint256(2)],
            [uint256(9), uint256(9)]
        ];
        uint256[2][6] memory w = [
            [uint256(1), uint256(1)],
            [uint256(16), uint256(18)],
            [uint256(16), uint256(17)],
            [uint256(16), uint256(16)],
            [uint256(17), uint256(16)],
            [uint256(18), uint256(16)]
        ];
        for (uint256 i; i < 6; i++) {
            _play(go, black, b[i][0], b[i][1]);
            _play(go, white, w[i][0], w[i][1]);
        }
    }

    // ---- Test 1: basic capture in the corner ----
    function test_CornerCapture() public {
        Go go = _deploy();
        _play(go, black, 1, 0);
        _play(go, white, 0, 0);
        _play(go, black, 0, 1);
        assertEq(go.stateAt(0, 0), 0, "corner capture removes stone");
        assertEq(go.capturedByBlack(), 1, "capture count credited to Black");
    }

    // ---- Test 2: turn enforcement & access control ----
    function test_TurnEnforcementAndAccessControl() public {
        Go go = _deploy();

        vm.prank(white);
        vm.expectRevert(Go.NotYourTurn.selector);
        go.play(3, 3);

        vm.prank(stranger);
        vm.expectRevert(Go.NotAPlayer.selector);
        go.play(3, 3);

        vm.prank(black);
        vm.expectRevert(Go.OffBoard.selector);
        go.play(19, 0);

        _play(go, black, 3, 3);

        vm.prank(white);
        vm.expectRevert(Go.Occupied.selector);
        go.play(3, 3);
    }

    // ---- Test 3: suicide forbidden ----
    function test_SuicideForbidden() public {
        Go go = _deploy();
        _play(go, black, 1, 0);
        _play(go, white, 10, 10);
        _play(go, black, 0, 1);

        vm.prank(white);
        vm.expectRevert(Go.SuicideForbidden.selector);
        go.play(0, 0);
    }

    // ---- Test 4: connecting into a group with 0 immediate liberties is legal ----
    function test_ConnectingIntoZeroLibertyGroupIsLegal() public {
        Go go = _deploy();
        _play(go, black, 1, 0);
        _play(go, white, 10, 10);
        _play(go, black, 0, 1);
        _play(go, white, 11, 10);
        _play(go, black, 0, 0);
        assertEq(go.stateAt(0, 0), 1, "eye-filling connection is legal");
    }

    // ---- Test 5: positional superko (ko) ----
    function test_PositionalSuperKo() public {
        Go go = _deploy();
        _play(go, black, 1, 0);
        _play(go, white, 2, 0);
        _play(go, black, 0, 1);
        _play(go, white, 1, 1);
        _play(go, black, 1, 2);
        _play(go, white, 2, 2);
        _play(go, black, 15, 15);
        _play(go, white, 3, 1);
        _play(go, black, 2, 1); // takes the ko
        assertEq(go.stateAt(1, 1), 0, "ko capture succeeded");

        vm.prank(white);
        vm.expectRevert(Go.KoViolation.selector);
        go.play(1, 1);

        _play(go, white, 16, 16); // ko threat elsewhere
        _play(go, black, 17, 17);
        _play(go, white, 1, 1); // retake now legal
        assertEq(go.stateAt(2, 1), 0, "ko retake legal after intervening moves");
    }

    // ---- Test 6: isLegalMove mirrors play() ----
    function test_IsLegalMoveMirrorsPlay() public {
        Go go = _deploy();
        _play(go, black, 1, 0);
        _play(go, white, 10, 10);
        _play(go, black, 0, 1);

        assertFalse(go.isLegalMove(0, 0), "isLegalMove false for suicide");
        assertFalse(go.isLegalMove(1, 0), "isLegalMove false for occupied");
        assertTrue(go.isLegalMove(5, 5), "isLegalMove true for open point");
    }

    // ---- Test 7: AUTOMATIC DEAD-STONE VERDICT + mutual acceptance ----
    function test_AutomaticDeadStoneVerdictAndMutualAcceptance() public {
        Go go = _deploy();
        _placeAlternating(go);
        _pass(go, black);

        uint256 gasBefore = gasleft();
        _pass(go, white);
        console2.log("gas for scoring pass (influence analysis):", gasBefore - gasleft());

        assertEq(uint256(go.phase()), 1, "two passes enter Scoring phase");
        assertTrue(go.proposedDead(1, 1), "dead white stone identified");
        assertFalse(go.proposedDead(2, 1), "black wall not marked dead");
        assertFalse(go.proposedDead(16, 17), "white wall not marked dead");
        assertFalse(go.proposedDead(9, 9), "lone black stone not marked dead");

        // After removing W(1,1): black = 6 stones + 4-pt pocket = 10 -> 20 half-pts
        // white = 5 stones + 4-pt pocket = 9 -> 18 + 15 komi = 33 half-pts
        assertEq(go.proposedBlackScoreX2(), 20, "proposed black score 20");
        assertEq(go.proposedWhiteScoreX2(), 33, "proposed white score 33");

        vm.prank(black);
        vm.expectRevert(Go.GameNotActive.selector);
        go.play(5, 5);

        vm.prank(stranger);
        vm.expectRevert(Go.ScoringWindowStillOpen.selector);
        go.finalizeScore();

        _accept(go, black);
        assertEq(uint256(go.phase()), 1, "one acceptance is not enough");
        _accept(go, white);
        assertEq(uint256(go.phase()), 2, "both acceptances finalize");

        assertEq(go.stateAt(1, 1), 0, "dead stone removed from final board");
        assertEq(go.blackScoreX2(), 20, "final black score recorded");
        assertEq(go.whiteScoreX2(), 33, "final white score recorded");
        assertEq(uint256(go.result()), 2, "white wins");
    }

    // ---- Test 8: DISPUTE -> resume -> capture -> scored as-is ----
    function test_DisputeResumeCaptureScoredAsIs() public {
        Go go = _deploy();
        _placeAlternating(go);
        _pass(go, black);
        _pass(go, white);
        assertEq(uint256(go.phase()), 1, "in Scoring before dispute");

        vm.prank(stranger);
        vm.expectRevert(Go.NotAPlayer.selector);
        go.disputeScore();

        vm.prank(black);
        go.disputeScore();
        assertEq(uint256(go.phase()), 0, "dispute resumes play");
        assertEq(go.turn(), black, "disputer is on move");

        // Black now actually captures the disputed stone
        _play(go, black, 1, 0);
        _pass(go, white);
        _play(go, black, 0, 1); // captures W(1,1)
        assertEq(go.stateAt(1, 1), 0, "disputed stone captured on the board");
        assertEq(go.capturedByBlack(), 1, "disputed stone captured on the board");

        _pass(go, white);
        _pass(go, black);
        assertEq(uint256(go.phase()), 2, "second ending finishes immediately (as-is)");

        // black: 8 stones + (0,0) + (1,1) = 10 -> 20; white: 5 + 4 = 9 -> 33
        assertEq(go.blackScoreX2(), 20, "as-is black score 20");
        assertEq(go.whiteScoreX2(), 33, "as-is white score 33");
    }

    // ---- Test 8b: dispute clears the rejected verdict ----
    function test_DisputeClearsRejectedVerdict() public {
        Go go = _deploy();
        _placeAlternating(go);
        _pass(go, black);
        _pass(go, white);
        assertTrue(go.proposedDead(1, 1), "dead stone proposed before dispute");
        assertGt(go.scoringDeadline(), 0, "deadline set before dispute");

        vm.prank(black);
        go.disputeScore();

        for (uint256 y; y < 19; y++) {
            for (uint256 x; x < 19; x++) {
                assertFalse(go.proposedDead(x, y), "dead mask cleared");
            }
        }
        assertEq(go.proposedBlackScoreX2(), 0, "proposed black score cleared");
        assertEq(go.proposedWhiteScoreX2(), 0, "proposed white score cleared");
        assertEq(go.scoringDeadline(), 0, "deadline cleared");
        assertEq(go.getGameState().deadline, 0, "game state deadline cleared");
        assertEq(go.stateAt(1, 1), 2, "disputed stone still on the board");
    }

    // ---- Test 8c: the scoring proposal in one call ----
    function _assertNoProposal(Go go) internal view {
        Go.ScoringState memory empty;
        assertEq(abi.encode(go.getScoringState()), abi.encode(empty), "no proposal");
    }

    /// @dev The proposal for _placeAlternating(): only W(1,1) is dead.
    function _assertProposal(Go go, bool acceptedByBlack, bool acceptedByWhite, uint256 deadline) internal view {
        Go.ScoringState memory state = go.getScoringState();
        assertEq(state.blackX2, 20, "proposed black score");
        assertEq(state.whiteX2, 33, "proposed white score");
        for (uint256 p; p < 361; p++) {
            assertEq(state.dead[p], p == 1 * 19 + 1, "only the white stone at (1,1) is dead");
        }
        assertEq(state.acceptedByBlack, acceptedByBlack, "black's acceptance");
        assertEq(state.acceptedByWhite, acceptedByWhite, "white's acceptance");
        assertEq(state.deadline, deadline, "scoring deadline");
    }

    function test_ScoringStateFollowsTheProposal() public {
        Go go = _deploy();
        _placeAlternating(go);
        _pass(go, black);
        _assertNoProposal(go);

        _pass(go, white);
        uint256 deadline = block.timestamp + go.SCORING_WINDOW();
        _assertProposal(go, false, false, deadline);

        _accept(go, white);
        _assertProposal(go, false, true, deadline);

        _accept(go, black);
        assertEq(uint256(go.phase()), uint256(Go.Phase.Finished), "game finished");
        _assertProposal(go, true, true, deadline);
    }

    function test_ScoringStateIsEmptyFromADisputeOn() public {
        Go go = _deploy();
        _placeAlternating(go);
        _pass(go, black);
        _pass(go, white);
        _accept(go, black);
        _assertProposal(go, true, false, go.scoringDeadline());

        vm.prank(white);
        go.disputeScore();
        _assertNoProposal(go);

        _pass(go, white);
        _pass(go, black);
        assertEq(uint256(go.phase()), uint256(Go.Phase.Finished), "game finished");
        _assertNoProposal(go);
    }

    function test_ScoringStateKeepsTheProposalAfterResignation() public {
        Go go = _deploy();
        _placeAlternating(go);
        _pass(go, black);
        _pass(go, white);
        uint256 deadline = go.scoringDeadline();

        vm.prank(white);
        go.resign();
        _assertProposal(go, false, false, deadline);
    }

    /// @dev Stones on both sides of point 256, where the dead mask changes word.
    function test_ScoringStateMatchesProposedDead() public {
        Go go = _deploy();
        // White seals the bottom-right 2x2 pocket around a dead black stone at (17,17)
        _play(go, black, 17, 17);
        _play(go, white, 16, 18);
        _play(go, black, 2, 0);
        _play(go, white, 16, 17);
        _play(go, black, 2, 1);
        _play(go, white, 16, 16);
        _play(go, black, 2, 2);
        _play(go, white, 17, 16);
        _play(go, black, 1, 2);
        _play(go, white, 18, 16);
        _play(go, black, 0, 2);
        _play(go, white, 1, 1);
        _pass(go, black);
        _pass(go, white);

        Go.ScoringState memory state = go.getScoringState();
        assertTrue(state.dead[1 * 19 + 1], "white stone at (1,1) dead");
        assertTrue(state.dead[17 * 19 + 17], "black stone at (17,17) dead");
        for (uint256 p; p < 361; p++) {
            assertEq(state.dead[p], go.proposedDead(p % 19, p / 19), "same as proposedDead()");
        }
    }

    // ---- Test 9: timeout finalization by anyone ----
    function test_TimeoutFinalizationByAnyone() public {
        Go go = _deploy();
        _placeAlternating(go);
        _pass(go, black);
        _pass(go, white);

        vm.warp(block.timestamp + 24 hours + 1);

        vm.prank(stranger);
        go.finalizeScore();

        assertEq(uint256(go.phase()), 2, "timeout finalize by third party");
        assertEq(go.stateAt(1, 1), 0, "timeout final board has dead stone removed");
        assertEq(go.blackScoreX2(), 20, "timeout final black score");
        assertEq(go.whiteScoreX2(), 33, "timeout final white score");
    }

    // ---- Test 10: no false positives on a simple finished board ----
    function test_NoFalsePositivesOnSimpleFinishedBoard() public {
        Go go = _deploy();
        _play(go, black, 10, 10);
        _pass(go, white);
        _pass(go, black);

        assertEq(uint256(go.phase()), 1, "scoring phase entered");
        assertFalse(go.proposedDead(10, 10), "lone live stone not marked dead");
        assertEq(go.proposedBlackScoreX2(), 722, "proposed 722 for black");
        assertEq(go.proposedWhiteScoreX2(), 15, "proposed komi only for white");

        _accept(go, black);
        _accept(go, white);
        assertEq(uint256(go.result()), 1, "black wins whole board");
    }

    // ---- Test 11: pass chain resets on a move ----
    function test_PassChainResetsOnMove() public {
        Go go = _deploy();
        _pass(go, black);
        _play(go, white, 5, 5);
        _pass(go, black);
        assertEq(uint256(go.phase()), 0, "non-consecutive passes stay in Playing");
        _pass(go, white);
        assertEq(uint256(go.phase()), 1, "consecutive passes enter Scoring");
    }

    // ---- Test 12: dame region is neutral in live score preview ----
    function test_DameRegionNeutralInLiveScorePreview() public {
        Go go = _deploy();
        _play(go, black, 0, 0);
        _play(go, white, 18, 18);
        (int256 b2, int256 w2) = go.currentScore();
        assertEq(b2, 2, "mixed-border region neutral (black)");
        assertEq(w2, 17, "mixed-border region neutral (white)");
    }

    // ---- Test 13: resignation (also allowed during Scoring) ----
    function test_Resignation() public {
        Go go = _deploy();
        _play(go, black, 3, 3);
        vm.prank(black);
        go.resign();
        assertEq(uint256(go.phase()), 2, "resignation ends game");
        assertEq(uint256(go.result()), 2, "opponent wins on resignation");

        Go go2 = _deploy();
        _play(go2, black, 3, 3);
        _pass(go2, white);
        _pass(go2, black);
        vm.prank(white);
        go2.resign();
        assertEq(uint256(go2.phase()), 2, "resignation during Scoring allowed");
        assertEq(uint256(go2.result()), 1, "resignation during Scoring allowed");
    }

    // ---- Test 13b: the reason the game ended ----
    function test_EndReasonScoreOnMutualAcceptance() public {
        Go go = _deploy();
        assertEq(uint256(go.endReason()), uint256(Go.EndReason.None), "no reason while playing");
        _placeAlternating(go);
        _pass(go, black);
        _pass(go, white);
        assertEq(uint256(go.getGameState().reason), uint256(Go.EndReason.None), "no reason while scoring");

        _accept(go, black);
        _expectGameEnded(go, Go.Result.WhiteWins, Go.EndReason.Score, 20, 33);
        _accept(go, white);
        _assertEnded(go, Go.Result.WhiteWins, Go.EndReason.Score);
    }

    function test_EndReasonScoreAfterScoringWindow() public {
        Go go = _deploy();
        _placeAlternating(go);
        _pass(go, black);
        _pass(go, white);
        vm.warp(go.scoringDeadline() + 1);

        _expectGameEnded(go, Go.Result.WhiteWins, Go.EndReason.Score, 20, 33);
        go.finalizeScore();
        _assertEnded(go, Go.Result.WhiteWins, Go.EndReason.Score);
    }

    function test_EndReasonScoreAfterDispute() public {
        Go go = _deploy();
        _play(go, black, 10, 10);
        _pass(go, white);
        _pass(go, black);
        vm.prank(white);
        go.disputeScore();
        _pass(go, white);

        _expectGameEnded(go, Go.Result.BlackWins, Go.EndReason.Score, 722, 15);
        _pass(go, black);
        _assertEnded(go, Go.Result.BlackWins, Go.EndReason.Score);
    }

    function test_EndReasonResignation() public {
        Go go = _deploy();
        _expectGameEnded(go, Go.Result.WhiteWins, Go.EndReason.Resignation, 0, 0);
        vm.prank(black);
        go.resign();
        _assertEnded(go, Go.Result.WhiteWins, Go.EndReason.Resignation);
    }

    function test_EndReasonResignationDuringScoring() public {
        Go go = _deploy();
        _pass(go, black);
        _pass(go, white);
        _expectGameEnded(go, Go.Result.BlackWins, Go.EndReason.Resignation, 0, 0);
        vm.prank(white);
        go.resign();
        _assertEnded(go, Go.Result.BlackWins, Go.EndReason.Resignation);
    }

    // ---- Test 14: multi-stone group capture ----
    function test_MultiStoneGroupCapture() public {
        Go go = _deploy();
        _play(go, black, 1, 0);
        _play(go, white, 1, 1);
        _play(go, black, 2, 0);
        _play(go, white, 2, 1);
        _play(go, black, 0, 1);
        _play(go, white, 15, 15);
        _play(go, black, 3, 1);
        _play(go, white, 16, 15);
        _play(go, black, 1, 2);
        _play(go, white, 17, 15);
        _play(go, black, 2, 2);

        assertEq(go.capturedByBlack(), 2, "two-stone group captured");
        assertEq(go.stateAt(1, 1), 0, "two-stone group captured");
        assertEq(go.stateAt(2, 1), 0, "two-stone group captured");
    }

    // ---- Test 15: move clock ----
    function test_MoveTimeLimitIsReadable() public {
        assertEq(_deploy().moveTimeLimit(), MOVE_TIME_LIMIT, "limit given at deployment");
        assertEq(_deployWith(5 minutes, KOMI_X2).moveTimeLimit(), 5 minutes, "shortest limit");
        assertEq(_deployWith(30 days, KOMI_X2).moveTimeLimit(), 30 days, "longest limit");
    }

    function test_MoveTimeLimitOutOfRange() public {
        _expectInvalidOptions(_options(5 minutes - 1, KOMI_X2, 0), "move time limit out of range");
        _expectInvalidOptions(_options(30 days + 1, KOMI_X2, 0), "move time limit out of range");
        _expectInvalidOptions(_options(2 ** 32 + 3 days, KOMI_X2, 0), "move time limit out of range");
    }

    function _expectTurnStarted(Go go, address player) internal {
        vm.expectEmit(address(go));
        emit Go.TurnStarted(player, block.timestamp + MOVE_TIME_LIMIT);
    }

    function _assertClock(Go go, uint256 deadline) internal view {
        assertEq(go.turnDeadline(), deadline, "turn deadline");
        assertEq(go.getGameState().turnDeadline, deadline, "turn deadline in game state");
    }

    function test_ClockStartsAtInitializationAndRestartsEachTurn() public {
        Go go = _clone();
        skip(1 days);
        _expectTurnStarted(go, black);
        go.initialize(black, white, _options(MOVE_TIME_LIMIT, KOMI_X2, 0));
        _assertClock(go, block.timestamp + MOVE_TIME_LIMIT);

        skip(1 hours);
        _expectTurnStarted(go, white);
        _play(go, black, 3, 3);
        _assertClock(go, block.timestamp + MOVE_TIME_LIMIT);

        skip(1 hours);
        _expectTurnStarted(go, black);
        _pass(go, white);
        _assertClock(go, block.timestamp + MOVE_TIME_LIMIT);
    }

    function test_ClockStopsDuringScoringAndRestartsOnDispute() public {
        Go go = _deploy();
        _pass(go, black);
        _pass(go, white);
        _assertClock(go, 0);

        skip(1 hours);
        _expectTurnStarted(go, white);
        vm.prank(white);
        go.disputeScore();
        _assertClock(go, block.timestamp + MOVE_TIME_LIMIT);

        _pass(go, white);
        _pass(go, black);
        _assertClock(go, 0);
    }

    function test_ClaimTimeoutRevertsUntilDeadlineHasPassed() public {
        Go go = _deploy();
        vm.warp(go.turnDeadline());
        vm.prank(white);
        vm.expectRevert(Go.MoveTimeNotElapsed.selector);
        go.claimTimeout();

        skip(1);
        _expectGameEnded(go, Go.Result.WhiteWins, Go.EndReason.Timeout, 0, 0);
        vm.prank(white);
        go.claimTimeout();
        _assertEnded(go, Go.Result.WhiteWins, Go.EndReason.Timeout);
        _assertClock(go, 0);

        vm.expectRevert(Go.GameNotActive.selector);
        go.claimTimeout();
    }

    function test_ClaimTimeoutByAnyoneAgainstWhite() public {
        Go go = _deploy();
        _play(go, black, 3, 3);
        vm.warp(go.turnDeadline() + 1);

        _expectGameEnded(go, Go.Result.BlackWins, Go.EndReason.Timeout, 0, 0);
        vm.prank(stranger);
        go.claimTimeout();
        _assertEnded(go, Go.Result.BlackWins, Go.EndReason.Timeout);
    }

    function test_LateMoveCountsUntilTimeoutIsClaimed() public {
        Go go = _deploy();
        vm.warp(go.turnDeadline() + 1);
        _play(go, black, 3, 3);
        assertEq(go.stateAt(3, 3), 1, "late move played");

        vm.expectRevert(Go.MoveTimeNotElapsed.selector);
        go.claimTimeout();

        vm.warp(go.turnDeadline() + 1);
        _pass(go, white);
        vm.expectRevert(Go.MoveTimeNotElapsed.selector);
        go.claimTimeout();
    }

    function test_ClaimTimeoutAroundDispute() public {
        Go go = _deploy();
        _pass(go, black);
        _pass(go, white);
        skip(MOVE_TIME_LIMIT + 1);
        vm.expectRevert(Go.GameNotActive.selector);
        go.claimTimeout();

        vm.prank(white);
        go.disputeScore();
        vm.expectRevert(Go.MoveTimeNotElapsed.selector);
        go.claimTimeout();

        vm.warp(go.turnDeadline() + 1);
        go.claimTimeout();
        _assertEnded(go, Go.Result.BlackWins, Go.EndReason.Timeout);
    }

    // ---- Test 16: offers to cancel or draw ----
    function _offer(Go go, address player, Go.Offer kind) internal {
        vm.expectEmit(address(go));
        emit Go.OfferMade(player, kind);
        vm.prank(player);
        go.makeOffer(kind);
    }

    function _assertOffers(Go go, Go.Offer blackOffer, Go.Offer whiteOffer) internal view {
        assertEq(uint256(go.blackOffer()), uint256(blackOffer), "black offer");
        assertEq(uint256(go.whiteOffer()), uint256(whiteOffer), "white offer");
        Go.GameState memory state = go.getGameState();
        assertEq(uint256(state.blackOffer), uint256(blackOffer), "black offer in game state");
        assertEq(uint256(state.whiteOffer), uint256(whiteOffer), "white offer in game state");
    }

    function test_EitherPlayerMakesReplacesAndWithdrawsAnOffer() public {
        Go go = _deploy();
        uint256 deadline = go.turnDeadline();
        skip(1 hours);

        _offer(go, white, Go.Offer.Cancel);
        _assertOffers(go, Go.Offer.None, Go.Offer.Cancel);
        _offer(go, black, Go.Offer.Draw);
        _assertOffers(go, Go.Offer.Draw, Go.Offer.Cancel);
        _offer(go, white, Go.Offer.Draw);
        _assertOffers(go, Go.Offer.Draw, Go.Offer.Draw);

        vm.expectEmit(address(go));
        emit Go.OfferWithdrawn(black);
        vm.prank(black);
        go.withdrawOffer();
        _assertOffers(go, Go.Offer.None, Go.Offer.Draw);
        vm.prank(white);
        go.withdrawOffer();
        _assertOffers(go, Go.Offer.None, Go.Offer.None);

        assertEq(uint256(go.phase()), uint256(Go.Phase.Playing), "offers don't end the game");
        assertEq(go.turn(), black, "offers don't change the turn");
        _assertClock(go, deadline);
    }

    function test_InvalidOffersAndWithdrawals() public {
        Go go = _deploy();
        vm.prank(stranger);
        vm.expectRevert(Go.NotAPlayer.selector);
        go.makeOffer(Go.Offer.Draw);

        vm.prank(black);
        vm.expectRevert(Go.NoSuchOffer.selector);
        go.makeOffer(Go.Offer.None);

        _offer(go, black, Go.Offer.Draw);
        vm.prank(stranger);
        vm.expectRevert(Go.NotAPlayer.selector);
        go.withdrawOffer();
        vm.prank(white);
        vm.expectRevert(Go.NoSuchOffer.selector);
        go.withdrawOffer();
        _assertOffers(go, Go.Offer.Draw, Go.Offer.None);
    }

    function test_OffersLapseOnMovePassScoringAndDispute() public {
        Go go = _deploy();
        _offer(go, black, Go.Offer.Draw);
        _offer(go, white, Go.Offer.Cancel);
        _play(go, black, 3, 3);
        _assertOffers(go, Go.Offer.None, Go.Offer.None);

        _offer(go, black, Go.Offer.Draw);
        _offer(go, white, Go.Offer.Cancel);
        _pass(go, white);
        _assertOffers(go, Go.Offer.None, Go.Offer.None);

        _offer(go, black, Go.Offer.Draw);
        _offer(go, white, Go.Offer.Cancel);
        _pass(go, black);
        assertEq(uint256(go.phase()), uint256(Go.Phase.Scoring), "scoring");
        _assertOffers(go, Go.Offer.None, Go.Offer.None);

        _offer(go, black, Go.Offer.Draw);
        _offer(go, white, Go.Offer.Cancel);
        _accept(go, black);
        _assertOffers(go, Go.Offer.Draw, Go.Offer.Cancel);
        vm.prank(white);
        go.disputeScore();
        _assertOffers(go, Go.Offer.None, Go.Offer.None);
    }

    function _expectAcceptReverts(Go go, address player, Go.Offer kind, bytes4 selector) internal {
        vm.prank(player);
        vm.expectRevert(selector);
        go.acceptOffer(kind);
    }

    function _acceptOffer(Go go, address player, Go.Offer kind, Go.Result result) internal {
        vm.expectEmit(address(go));
        emit Go.OfferAccepted(player, kind);
        _expectGameEnded(go, result, Go.EndReason.Agreement, 0, 0);
        vm.prank(player);
        go.acceptOffer(kind);
        _assertEnded(go, result, Go.EndReason.Agreement);
        _assertOffers(go, Go.Offer.None, Go.Offer.None);
        _assertClock(go, 0);
    }

    function test_DrawByAgreement() public {
        Go go = _deploy();
        _play(go, black, 3, 3);
        _offer(go, black, Go.Offer.Draw);
        _acceptOffer(go, white, Go.Offer.Draw, Go.Result.Draw);
    }

    function test_CancelByAgreement() public {
        Go go = _deploy();
        _offer(go, white, Go.Offer.Cancel);
        _acceptOffer(go, black, Go.Offer.Cancel, Go.Result.Canceled);
    }

    function test_AgreementDuringScoring() public {
        Go go = _deploy();
        _placeAlternating(go);
        _pass(go, black);
        _pass(go, white);
        _offer(go, white, Go.Offer.Draw);
        _acceptOffer(go, black, Go.Offer.Draw, Go.Result.Draw);

        vm.warp(go.scoringDeadline() + 1);
        vm.expectRevert(Go.NotInScoringPhase.selector);
        go.finalizeScore();
    }

    function test_LateAcceptanceCountsUntilTheGameIsEnded() public {
        Go go = _deploy();
        _offer(go, white, Go.Offer.Draw);
        vm.warp(go.turnDeadline() + 1);
        _acceptOffer(go, black, Go.Offer.Draw, Go.Result.Draw);

        Go go2 = _deploy();
        _offer(go2, white, Go.Offer.Draw);
        vm.warp(go2.turnDeadline() + 1);
        go2.claimTimeout();
        _expectAcceptReverts(go2, black, Go.Offer.Draw, Go.GameNotActive.selector);
    }

    function test_OnlyTheOpponentAccepts() public {
        Go go = _deploy();
        _offer(go, black, Go.Offer.Draw);
        _expectAcceptReverts(go, black, Go.Offer.Draw, Go.NoSuchOffer.selector);
        _expectAcceptReverts(go, stranger, Go.Offer.Draw, Go.NotAPlayer.selector);
        assertEq(uint256(go.phase()), uint256(Go.Phase.Playing), "game goes on");
    }

    function test_AcceptingRequiresTheStandingKind() public {
        Go go = _deploy();
        _expectAcceptReverts(go, white, Go.Offer.None, Go.NoSuchOffer.selector);
        _expectAcceptReverts(go, white, Go.Offer.Draw, Go.NoSuchOffer.selector);

        _offer(go, black, Go.Offer.Draw);
        _offer(go, black, Go.Offer.Cancel);
        _expectAcceptReverts(go, white, Go.Offer.Draw, Go.NoSuchOffer.selector);
        _expectAcceptReverts(go, white, Go.Offer.None, Go.NoSuchOffer.selector);
        _acceptOffer(go, white, Go.Offer.Cancel, Go.Result.Canceled);
    }

    function test_WithdrawnOrLapsedOfferCannotBeAccepted() public {
        Go go = _deploy();
        _offer(go, black, Go.Offer.Draw);
        vm.prank(black);
        go.withdrawOffer();
        _expectAcceptReverts(go, white, Go.Offer.Draw, Go.NoSuchOffer.selector);

        _offer(go, black, Go.Offer.Draw);
        _play(go, black, 3, 3);
        _expectAcceptReverts(go, white, Go.Offer.Draw, Go.NoSuchOffer.selector);
    }

    function test_CrossingOffersWaitForAnAcceptance() public {
        Go go = _deploy();
        _offer(go, black, Go.Offer.Draw);
        _offer(go, white, Go.Offer.Draw);
        assertEq(uint256(go.phase()), uint256(Go.Phase.Playing), "same offers don't end the game");
        _acceptOffer(go, black, Go.Offer.Draw, Go.Result.Draw);

        Go go2 = _deploy();
        _offer(go2, black, Go.Offer.Draw);
        _offer(go2, white, Go.Offer.Cancel);
        _expectAcceptReverts(go2, black, Go.Offer.Draw, Go.NoSuchOffer.selector);
        _acceptOffer(go2, black, Go.Offer.Cancel, Go.Result.Canceled);
    }

    function test_NoOffersOnceTheGameIsFinished() public {
        Go go = _deploy();
        _offer(go, black, Go.Offer.Draw);
        vm.prank(white);
        go.resign();
        _assertOffers(go, Go.Offer.None, Go.Offer.None);

        vm.prank(black);
        vm.expectRevert(Go.GameNotActive.selector);
        go.makeOffer(Go.Offer.Draw);
        vm.prank(black);
        vm.expectRevert(Go.GameNotActive.selector);
        go.withdrawOffer();
        _expectAcceptReverts(go, white, Go.Offer.Draw, Go.GameNotActive.selector);
    }

    // ---- Test 17: komi ----
    function test_KomiIsReadableAndCountsForWhite() public {
        uint256[4] memory komis = [uint256(0), 13, 15, 100];
        for (uint256 i; i < komis.length; i++) {
            Go go = _deployWith(MOVE_TIME_LIMIT, komis[i]);
            assertEq(go.komiX2(), komis[i], "komi given at deployment");
            (int256 blackX2, int256 whiteX2) = go.currentScore();
            assertEq(blackX2, 0, "no komi for Black");
            assertEq(whiteX2, int256(komis[i]), "komi in the live score");
        }
    }

    function test_KomiOutOfRange() public {
        _expectInvalidOptions(_options(MOVE_TIME_LIMIT, 101, 0), "komi out of range");
        _expectInvalidOptions(_options(MOVE_TIME_LIMIT, 256 + 15, 0), "komi out of range");
        _expectInvalidOptions(_options(MOVE_TIME_LIMIT, type(uint256).max, 0), "komi out of range");
    }

    // The shared endgame position is worth 10 points to Black and 9 to White.
    function test_KomiDecidesACloseGame() public {
        _assertOutcomeWithKomi(0, Go.Result.BlackWins);
        _assertOutcomeWithKomi(1, Go.Result.BlackWins);
        _assertOutcomeWithKomi(2, Go.Result.Draw);
        _assertOutcomeWithKomi(3, Go.Result.WhiteWins);
    }

    function _assertOutcomeWithKomi(uint256 komiX2, Go.Result result) internal {
        Go go = _deployWith(MOVE_TIME_LIMIT, komiX2);
        _placeAlternating(go);
        _pass(go, black);
        _pass(go, white);
        assertEq(go.proposedBlackScoreX2(), 20, "proposed black score");
        assertEq(go.proposedWhiteScoreX2(), int256(18 + komiX2), "proposed white score");

        vm.warp(go.scoringDeadline() + 1);
        _expectGameEnded(go, result, Go.EndReason.Score, 20, int256(18 + komiX2));
        go.finalizeScore();
        _assertEnded(go, result, Go.EndReason.Score);
    }

    function test_TieAfterDisputeIsADraw() public {
        Go go = _deployWith(MOVE_TIME_LIMIT, 0);
        _play(go, black, 3, 3);
        _play(go, white, 15, 15);
        _pass(go, black);
        _pass(go, white);
        vm.prank(black);
        go.disputeScore();

        _pass(go, black);
        _expectGameEnded(go, Go.Result.Draw, Go.EndReason.Score, 2, 2);
        _pass(go, white);
        _assertEnded(go, Go.Result.Draw, Go.EndReason.Score);
    }

    // ---- Test 18: handicap ----

    /// @dev Checks the whole board: the top, middle and bottom star points, each
    ///      drawn from left to right with X for a stone, and nothing elsewhere.
    function _assertHandicap(uint256 stones, string memory top, string memory middle, string memory bottom) internal {
        Go go = _deployWithHandicap(stones);
        assertEq(go.handicap(), stones, "handicap given at deployment");

        bytes[3] memory rows = [bytes(top), bytes(middle), bytes(bottom)];
        uint8[361] memory expected;
        uint256 count;
        for (uint256 i; i < 9; i++) {
            if (rows[i / 3][i % 3] == "X") {
                expected[(3 + 6 * (i / 3)) * 19 + 3 + 6 * (i % 3)] = 1;
                count++;
            }
        }
        assertEq(count, stones, "stones drawn");
        assertEq(abi.encode(go.getBoard()), abi.encode(expected), "handicap placement");
    }

    function test_HandicapPlacement() public {
        _assertHandicap(0, "...", "...", "...");
        _assertHandicap(2, "..X", "...", "X..");
        _assertHandicap(3, "..X", "...", "X.X");
        _assertHandicap(4, "X.X", "...", "X.X");
        _assertHandicap(5, "X.X", ".X.", "X.X");
        _assertHandicap(6, "X.X", "X.X", "X.X");
        _assertHandicap(7, "X.X", "XXX", "X.X");
        _assertHandicap(8, "XXX", "X.X", "XXX");
        _assertHandicap(9, "XXX", "XXX", "XXX");
    }

    function test_HandicapOutOfRange() public {
        uint256[4] memory invalid = [uint256(1), 10, 256 + 2, type(uint256).max];
        for (uint256 i; i < invalid.length; i++) {
            _expectInvalidOptions(_options(MOVE_TIME_LIMIT, KOMI_X2, invalid[i]), "handicap out of range");
        }
    }

    function test_WhiteMovesFirstInAHandicapGame() public {
        Go go = _clone();
        _expectTurnStarted(go, white);
        go.initialize(black, white, _options(MOVE_TIME_LIMIT, KOMI_X2, 2));
        assertEq(go.turn(), white, "White to move");
        assertEq(go.moveCount(), 0, "handicap stones are not moves");
        _assertClock(go, block.timestamp + MOVE_TIME_LIMIT);

        vm.prank(black);
        vm.expectRevert(Go.NotYourTurn.selector);
        go.play(9, 9);

        vm.prank(white);
        vm.expectRevert(Go.Occupied.selector);
        go.play(15, 3);

        _play(go, white, 9, 9);
        assertEq(go.stateAt(9, 9), 2, "white stone");
        assertEq(go.turn(), black, "then Black");
    }

    function test_BlackWinsIfWhiteNeverStartsAHandicapGame() public {
        Go go = _deployWithHandicap(9);
        vm.warp(go.turnDeadline() + 1);
        go.claimTimeout();
        _assertEnded(go, Go.Result.BlackWins, Go.EndReason.Timeout);
    }

    function test_HandicapStonesScoreWithoutCompensation() public {
        Go go = _deployWithHandicap(4);
        _pass(go, white);
        _pass(go, black);
        assertEq(go.proposedBlackScoreX2(), 361 * 2, "the whole board is Black's");
        assertEq(go.proposedWhiteScoreX2(), int256(KOMI_X2), "komi only");
    }

    // No short line of play leads back to the starting position, so this reads
    // its entry in seenPositions, the mapping in the last storage slot.
    function test_StartingPositionIsRegisteredForSuperko() public {
        uint256[3] memory handicaps = [uint256(0), 2, 9];
        for (uint256 i; i < handicaps.length; i++) {
            Go go = _deployWithHandicap(handicaps[i]);
            bytes32 position = keccak256(
                abi.encodePacked(
                    vm.load(address(go), bytes32(0)),
                    vm.load(address(go), bytes32(uint256(1))),
                    vm.load(address(go), bytes32(uint256(2)))
                )
            );
            bytes32 slot = keccak256(abi.encode(position, SEEN_POSITIONS_SLOT));
            assertEq(uint256(vm.load(address(go), slot)), 1, "starting position seen");
        }
    }

    // ---- Test 19: initialization ----
    function test_ImplementationIsLocked() public {
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        implementation.initialize(black, white, _options(MOVE_TIME_LIMIT, KOMI_X2, 0));

        vm.expectRevert(Go.GameNotActive.selector);
        implementation.claimTimeout();

        assertEq(implementation.black(), address(0), "no players");
    }

    function test_GameIsInitializedOnce() public {
        Go go = _deploy();
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        go.initialize(stranger, white, _options(MOVE_TIME_LIMIT, KOMI_X2, 0));
        assertEq(go.black(), black, "players unchanged");
    }

    function test_PlayersMustBeTwoAddresses() public {
        Go go = _clone();
        vm.expectRevert("zero address");
        go.initialize(address(0), white, _options(MOVE_TIME_LIMIT, KOMI_X2, 0));

        vm.expectRevert("zero address");
        go.initialize(black, address(0), _options(MOVE_TIME_LIMIT, KOMI_X2, 0));

        vm.expectRevert("players must differ");
        go.initialize(black, black, _options(MOVE_TIME_LIMIT, KOMI_X2, 0));
    }

    // ---- Gas sanity ----
    function test_GasSanity() public {
        uint256 gasBefore = gasleft();
        Go go = _deploy();
        console2.log("deployment gas:", gasBefore - gasleft());

        gasBefore = gasleft();
        _play(go, black, 9, 9);
        console2.log("gas for a simple play():", gasBefore - gasleft());
    }
}
