// SPDX-License-Identifier: GPL-3.0
pragma solidity ^0.8.39;

import {console2} from "forge-std/Test.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {Go} from "../src/Go.sol";
import {GoFactory} from "../src/GoFactory.sol";
import {DeployGoFactory} from "../script/Go.s.sol";
import {GoTestBase} from "./utils/GoTestBase.sol";

contract GoFactoryTest is GoTestBase {
    address constant ANYONE = address(0);

    address stranger = makeAddr("stranger");
    GoFactory factory;

    function setUp() public {
        factory = new GoFactory();
        implementation = factory.implementation();
    }

    // ---- Opening ----

    function test_OpenForAGivenOpponent() public {
        vm.expectEmit(address(factory));
        emit GoFactory.GameOpened(0, black, white, true, _options());
        uint256 id = _open(black, white, true);

        assertEq(id, 0, "first id");
        GoFactory.Game memory game = factory.getGame(id);
        assertEq(game.opener, black, "opener");
        assertEq(game.opponent, white, "opponent");
        assertTrue(game.openerIsBlack, "color");
        assertEq(game.moveTimeLimit, MOVE_TIME_LIMIT, "move time limit");
        assertEq(game.komiX2, KOMI_X2, "komi");
        assertEq(game.handicap, 0, "handicap");
        _assertStatus(id, GoFactory.Status.Open);
        assertEq(address(game.go), address(0), "nothing deployed before the opponent joins");
    }

    function test_OpenForAnyone() public {
        vm.expectEmit(address(factory));
        emit GoFactory.GameOpened(0, black, ANYONE, true, _options());
        uint256 id = _open(black, ANYONE, true);
        assertEq(factory.getGame(id).opponent, ANYONE, "no opponent yet");
        _assertStatus(id, GoFactory.Status.Open);
    }

    function test_InvalidOptionsRevertWhenOpening() public {
        _expectInvalid(5 minutes - 1, KOMI_X2, 0, "move time limit out of range");
        _expectInvalid(30 days + 1, KOMI_X2, 0, "move time limit out of range");
        _expectInvalid(2 ** 32 + 3 days, KOMI_X2, 0, "move time limit out of range");
        _expectInvalid(3 days, 101, 0, "komi out of range");
        _expectInvalid(3 days, 256 + 15, 0, "komi out of range");
        _expectInvalid(3 days, KOMI_X2, 1, "handicap out of range");
        _expectInvalid(3 days, KOMI_X2, 256 + 2, "handicap out of range");
        assertEq(factory.gameCount(), 0, "nothing opened");
    }

    function test_CannotOpenAgainstYourself() public {
        vm.prank(black);
        vm.expectRevert(GoFactory.CannotPlayYourself.selector);
        factory.openGame(black, true, _options());
    }

    // ---- Joining ----

    function test_JoinStartsTheGameAndItsClock() public {
        uint256 id = _open(black, white, true);
        skip(40 days);

        Go expected = Go(vm.computeCreateAddress(address(factory), vm.getNonce(address(factory))));
        vm.expectEmit(address(factory));
        emit GoFactory.GameStarted(id, black, white, expected);
        vm.expectEmit(address(expected));
        emit Go.GameStarted(black, white);
        Go go = _join(white, id);

        assertEq(address(go), address(expected), "address of the game");
        assertEq(address(factory.getGame(id).go), address(go), "game recorded");
        _assertStatus(id, GoFactory.Status.Started);
        assertEq(go.black(), black, "black");
        assertEq(go.white(), white, "white");
        assertEq(go.turn(), black, "Black to move");
        assertEq(go.turnDeadline(), block.timestamp + MOVE_TIME_LIMIT, "clock starts at join");
        assertEq(address(go).code.length, 45, "minimal proxy");
    }

    function test_AnyoneCanJoinAnUnreservedGame() public {
        uint256 id = _open(black, ANYONE, false);
        Go go = _join(stranger, id);
        assertEq(go.black(), stranger, "the opener picked White");
        assertEq(go.white(), black, "the opener picked White");
        assertEq(factory.getGame(id).opponent, stranger, "opponent recorded");
    }

    function testFuzz_GameHasTheTermsItWasOpenedWith(
        bool asBlack,
        uint256 moveTimeLimit,
        uint256 komiX2,
        uint256 handicap
    ) public {
        moveTimeLimit = bound(moveTimeLimit, 5 minutes, 30 days);
        komiX2 = bound(komiX2, 0, 100);
        handicap = bound(handicap, 0, 9);
        vm.assume(handicap != 1);

        vm.prank(black);
        uint256 id = factory.openGame(
            ANYONE, asBlack, Go.Options({moveTimeLimit: moveTimeLimit, komiX2: komiX2, handicap: handicap})
        );
        Go go = _join(white, id);
        assertEq(go.black(), asBlack ? black : white, "black");
        assertEq(go.white(), asBlack ? white : black, "white");
        assertEq(go.moveTimeLimit(), moveTimeLimit, "move time limit");
        assertEq(go.komiX2(), komiX2, "komi");
        assertEq(go.handicap(), handicap, "handicap");
        assertEq(go.turn(), handicap == 0 ? go.black() : go.white(), "first to move");
    }

    function test_ReservedGameIsForItsOpponentOnly() public {
        uint256 id = _open(black, white, true);
        _expectJoinReverts(stranger, id, GoFactory.ReservedForAnotherPlayer.selector);
        _join(white, id);
    }

    function test_CannotJoinYourOwnGame() public {
        _expectJoinReverts(black, _open(black, ANYONE, true), GoFactory.CannotPlayYourself.selector);
        _expectJoinReverts(black, _open(black, white, true), GoFactory.CannotPlayYourself.selector);
    }

    function test_StartedGameCannotBeJoinedOrWithdrawn() public {
        uint256 id = _open(black, ANYONE, true);
        Go go = _join(white, id);

        _expectJoinReverts(white, id, GoFactory.GameNotOpen.selector);
        _expectJoinReverts(stranger, id, GoFactory.GameNotOpen.selector);
        _expectWithdrawReverts(black, id, GoFactory.GameNotOpen.selector);
        assertEq(address(factory.getGame(id).go), address(go), "same game");
    }

    function test_UnknownGame() public {
        _open(black, white, true);
        _expectJoinReverts(white, 1, GoFactory.NoSuchGame.selector);
        _expectWithdrawReverts(black, 1, GoFactory.NoSuchGame.selector);
        vm.expectRevert(GoFactory.NoSuchGame.selector);
        factory.getGame(1);
    }

    // ---- Withdrawing ----

    function test_WithdrawnGameCannotBeJoined() public {
        uint256 id = _open(black, white, true);

        vm.expectEmit(address(factory));
        emit GoFactory.GameWithdrawn(id);
        vm.prank(black);
        factory.withdrawGame(id);

        _assertStatus(id, GoFactory.Status.Withdrawn);
        _expectJoinReverts(white, id, GoFactory.GameNotOpen.selector);
        _expectWithdrawReverts(black, id, GoFactory.GameNotOpen.selector);
    }

    function test_OnlyTheOpenerCanWithdraw() public {
        uint256 id = _open(black, white, true);
        _expectWithdrawReverts(white, id, GoFactory.NotTheOpener.selector);
        _expectWithdrawReverts(stranger, id, GoFactory.NotTheOpener.selector);
        _assertStatus(id, GoFactory.Status.Open);
    }

    // ---- Initialization ----

    function test_GamesAndImplementationCannotBeInitialized() public {
        Go go = _join(white, _open(black, white, true));

        vm.expectRevert(Initializable.InvalidInitialization.selector);
        go.initialize(stranger, white, _options());
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        implementation.initialize(stranger, white, _options());
    }

    // ---- Lists ----

    function test_GamesByPage() public {
        assertEq(factory.getGames(0, 10).length, 0, "no games yet");
        for (uint256 i; i < 5; i++) {
            _open(address(uint160(100 + i)), ANYONE, true);
        }
        assertEq(factory.gameCount(), 5, "count");

        _assertPage(0, 2, 2);
        _assertPage(2, 2, 2);
        _assertPage(4, 2, 1);
        _assertPage(0, 5, 5);
        _assertPage(5, 2, 0);
        _assertPage(6, 2, 0);
        _assertPage(1, 0, 0);
        _assertPage(3, type(uint256).max, 2);
        _assertPage(type(uint256).max, type(uint256).max, 0);
    }

    function test_GamesByPlayer() public {
        uint256 opened = _open(black, white, true);
        uint256 other = _open(stranger, ANYONE, true);
        uint256 joined = _open(stranger, black, true);
        _join(black, joined);

        assertEq(factory.gameCountOf(black), 2, "opened or joined");
        (uint256[] memory ids, GoFactory.Game[] memory page) = factory.getGamesOf(black, 0, 10);
        assertEq(ids.length, 2, "ids");
        assertEq(page.length, 2, "games");
        assertEq(ids[0], opened, "opened");
        assertEq(page[0].opener, black, "opened");
        assertEq(ids[1], joined, "joined");
        assertEq(page[1].opener, stranger, "joined");
        assertEq(uint256(page[1].status), uint256(GoFactory.Status.Started), "joined");

        (ids,) = factory.getGamesOf(stranger, 0, 10);
        assertEq(ids.length, 2, "listed once each");
        assertEq(ids[0], other);
        assertEq(ids[1], joined);

        (ids,) = factory.getGamesOf(black, 1, type(uint256).max);
        assertEq(ids.length, 1, "last page");
        assertEq(ids[0], joined, "last page");
        (ids, page) = factory.getGamesOf(black, 2, 1);
        assertEq(ids.length + page.length, 0, "past the end");
        (ids, page) = factory.getGamesOf(white, 0, 10);
        assertEq(ids.length + page.length, 0, "white never joined");
    }

    function test_OpeningGamesForSomeoneDoesNotFillTheirList() public {
        for (uint256 i; i < 50; i++) {
            _open(stranger, white, true);
        }
        assertEq(factory.gameCountOf(white), 0, "never agreed to any");

        _join(white, 7);
        (uint256[] memory ids,) = factory.getGamesOf(white, 0, 10);
        assertEq(ids.length, 1, "only the joined game");
        assertEq(ids[0], 7, "only the joined game");
    }

    // ---- A whole game ----

    function test_GamePlayedThroughToScoring() public {
        Go go = _join(white, _open(black, ANYONE, true));
        Go other = _join(black, _open(white, ANYONE, false));

        uint256 maxGas = _playUntilFull(go, 0);
        assertLt(maxGas, PLAY_GAS_CEILING);
        assertEq(uint256(go.phase()), uint256(Go.Phase.Scoring), "scoring");

        vm.prank(black);
        go.disputeScore();
        assertLt(_secondPassGas(go), SCORING_GAS_CEILING);
        assertEq(uint256(go.phase()), uint256(Go.Phase.Finished), "scored after a dispute");
        assertEq(uint256(go.endReason()), uint256(Go.EndReason.Score));
        assertGt(go.blackScoreX2() + go.whiteScoreX2(), 600, "crowded board");

        assertEq(other.moveCount(), 0, "games don't share state");
        assertEq(uint256(other.phase()), uint256(Go.Phase.Playing), "games don't share state");
    }

    function test_AcceptedScoreEndsTheGame() public {
        Go go = _join(white, _open(black, white, true));
        _play(go, 3, 3);
        uint256 gasUsed = _secondPassGas(go);
        console2.log("scoring pass through a proxy", gasUsed);
        assertLt(gasUsed, SCORING_GAS_CEILING);
        vm.prank(black);
        go.acceptScore();
        vm.prank(white);
        go.acceptScore();
        assertEq(uint256(go.phase()), uint256(Go.Phase.Finished), "finished");
    }

    // ---- Gas and deployment ----

    function test_JoiningIsMuchCheaperThanDeployingAGame() public {
        uint256 gasBefore = gasleft();
        new Go();
        uint256 deployment = gasBefore - gasleft();

        _cool(Go(address(factory)));
        vm.prank(black);
        gasBefore = gasleft();
        uint256 id = factory.openGame(white, true, _options());
        uint256 opening = gasBefore - gasleft();

        _cool(Go(address(factory)));
        vm.prank(white);
        gasBefore = gasleft();
        factory.joinGame(id);
        uint256 joining = gasBefore - gasleft();

        console2.log("execution gas of a full deployment", deployment);
        console2.log("execution gas to open, to join", opening, joining);
        assertLt((opening + joining) * 4, deployment);
    }

    function test_DeployScript() public {
        GoFactory deployed = new DeployGoFactory().run();
        assertEq(deployed.gameCount(), 0);
        assertGt(address(deployed.implementation()).code.length, 0);
    }

    // ---- Helpers ----

    function _options() internal pure returns (Go.Options memory) {
        return Go.Options({moveTimeLimit: MOVE_TIME_LIMIT, komiX2: KOMI_X2, handicap: 0});
    }

    function _open(address opener, address opponent, bool asBlack) internal returns (uint256) {
        vm.prank(opener);
        return factory.openGame(opponent, asBlack, _options());
    }

    function _join(address player, uint256 id) internal returns (Go) {
        vm.prank(player);
        return factory.joinGame(id);
    }

    function _expectInvalid(uint256 moveTimeLimit, uint256 komiX2, uint256 handicap, string memory reason) internal {
        vm.prank(black);
        vm.expectRevert(bytes(reason));
        factory.openGame(white, true, Go.Options({moveTimeLimit: moveTimeLimit, komiX2: komiX2, handicap: handicap}));
    }

    function _expectJoinReverts(address player, uint256 id, bytes4 reason) internal {
        vm.prank(player);
        vm.expectRevert(reason);
        factory.joinGame(id);
    }

    function _expectWithdrawReverts(address player, uint256 id, bytes4 reason) internal {
        vm.prank(player);
        vm.expectRevert(reason);
        factory.withdrawGame(id);
    }

    function _assertStatus(uint256 id, GoFactory.Status status) internal view {
        assertEq(uint256(factory.getGame(id).status), uint256(status), "status");
    }

    /// @dev Game `i` must have been opened by address 100 + i.
    function _assertPage(uint256 offset, uint256 limit, uint256 expected) internal view {
        GoFactory.Game[] memory page = factory.getGames(offset, limit);
        assertEq(page.length, expected, "page length");
        for (uint256 i; i < page.length; i++) {
            assertEq(page[i].opener, address(uint160(100 + offset + i)), "page content");
        }
    }
}
