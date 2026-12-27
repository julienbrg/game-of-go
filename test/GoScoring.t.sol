// SPDX-License-Identifier: GPL-3.0
pragma solidity ^0.8.39;

import {Test, console2} from "forge-std/Test.sol";
import {Go} from "../src/Go.sol";
import {ReferenceScoring} from "./utils/ReferenceScoring.sol";

contract GoScoringTest is Test {
    uint256 constant WIDTH = 19;
    uint256 constant BOARD_SIZE = 361;
    uint256 constant GAS_CEILING = 6_000_000;

    address black = makeAddr("black");
    address white = makeAddr("white");
    ReferenceScoring original = new ReferenceScoring();

    // ---- Same verdicts as the reference ----

    function testFuzz_VerdictMatchesReferenceOnScatteredStones(uint256 seed, uint256 density) public {
        _assertMatchesReference(_scattered(seed, bound(density, 0, 100)));
    }

    function testFuzz_VerdictMatchesReferenceOnTerritories(uint256 seed, uint256 noise) public {
        _assertMatchesReference(_territories(seed, bound(noise, 0, 40)));
    }

    // ---- Gas of the scoring pass ----

    function test_ScoringGasAfterRandomGames() public {
        uint256[5] memory lengths = [uint256(12), 60, 120, 200, 250];
        for (uint256 i; i < lengths.length; i++) {
            Go go = _playRandomGame(lengths[i], i);
            uint256 used = _scoringGas(go);
            console2.log("moves, scoring gas:", lengths[i], used);
            assertLt(used, GAS_CEILING);
        }
    }

    function test_ScoringGasOnEmptyBoard() public {
        uint256[3] memory b;
        _assertUnderCeiling("empty", b);
    }

    function test_ScoringGasOnCheckerboard() public {
        uint256[3] memory b;
        for (uint256 p; p < BOARD_SIZE; p++) {
            _put(b, p, p % 2 == 0 ? 1 : 2);
        }
        _assertUnderCeiling("checkerboard", b);
    }

    function test_ScoringGasOnIsolatedStones() public {
        uint256[3] memory b;
        for (uint256 p; p < BOARD_SIZE; p += 2) {
            _put(b, p, (p / 2) % 2 == 0 ? 1 : 2);
        }
        _assertUnderCeiling("isolated stones", b);
    }

    function test_ScoringGasOnSingleColor() public {
        uint256[3] memory b;
        for (uint256 p; p < BOARD_SIZE; p++) {
            _put(b, p, 1);
        }
        _assertUnderCeiling("single color", b);
    }

    function testFuzz_ScoringGasUnderCeiling(uint256 seed, uint256 density) public {
        Go go = _gameWith(_scattered(seed, bound(density, 0, 100)));
        assertLt(_scoringGas(go), GAS_CEILING);
    }

    // ---- Helpers ----

    function _assertUnderCeiling(string memory name, uint256[3] memory b) internal {
        uint256 used = _scoringGas(_gameWith(b));
        console2.log(name, used);
        assertLt(used, GAS_CEILING);
    }

    function _assertMatchesReference(uint256[3] memory b) internal {
        (uint256[2] memory mask, uint256 blackArea, uint256 whiteArea) = original.verdict(b);
        Go go = _gameWith(b);
        _scoringGas(go);

        assertEq(go.proposedBlackScoreX2(), int256(blackArea * 2), "black score");
        assertEq(go.proposedWhiteScoreX2(), int256(whiteArea * 2 + go.KOMI_X2()), "white score");
        for (uint256 p; p < BOARD_SIZE; p++) {
            bool dead = (mask[p >> 8] >> (p & 255)) & 1 == 1;
            assertEq(go.proposedDead(p % WIDTH, p / WIDTH), dead, "dead stone");
        }
    }

    /// @dev Passes twice and returns the gas of the second pass, with cold
    ///      storage and the 21,000 base cost, as in a transaction of its own.
    function _scoringGas(Go go) internal returns (uint256) {
        address first = go.turn();
        vm.prank(first);
        go.pass();

        vm.cool(address(go));
        vm.prank(first == black ? white : black);
        uint256 gasBefore = gasleft();
        go.pass();
        uint256 used = gasBefore - gasleft() + 21_000;
        assertEq(uint256(go.phase()), uint256(Go.Phase.Scoring));
        return used;
    }

    /// @dev A new game whose board, in storage slots 0 to 2, is set to `b`.
    function _gameWith(uint256[3] memory b) internal returns (Go go) {
        go = new Go(black, white);
        for (uint256 i; i < 3; i++) {
            vm.store(address(go), bytes32(i), bytes32(b[i]));
        }
        for (uint256 p; p < BOARD_SIZE; p += 40) {
            assertEq(go.stateAt(p % WIDTH, p / WIDTH), (b[p >> 7] >> ((p & 127) << 1)) & 3, "board layout");
        }
    }

    function _playRandomGame(uint256 moves, uint256 seed) internal returns (Go go) {
        go = new Go(black, white);
        uint256 played;
        for (uint256 nonce; played < moves; nonce++) {
            uint256 p = uint256(keccak256(abi.encode(seed, nonce))) % BOARD_SIZE;
            vm.prank(go.turn());
            try go.play(p % WIDTH, p / WIDTH) {
                played++;
            } catch {}
        }
    }

    /// @dev Stones of random colors on about `density` percent of the points.
    function _scattered(uint256 seed, uint256 density) internal pure returns (uint256[3] memory b) {
        for (uint256 p; p < BOARD_SIZE; p++) {
            uint256 r = uint256(keccak256(abi.encode(seed, p)));
            if (r % 100 < density) _put(b, p, 1 + ((r >> 128) & 1));
        }
    }

    /// @dev Two facing walls splitting the board, Black's on a random row and
    ///      White's on the next, with random stones on `noise` percent of the
    ///      points.
    function _territories(uint256 seed, uint256 noise) internal pure returns (uint256[3] memory b) {
        uint256 edge = 4 + seed % 11;
        for (uint256 p; p < BOARD_SIZE; p++) {
            uint256 r = uint256(keccak256(abi.encode(seed, p)));
            uint256 y = p / WIDTH;
            if (r % 100 < noise) _put(b, p, 1 + ((r >> 128) & 1));
            else if (y == edge) _put(b, p, 1);
            else if (y == edge + 1) _put(b, p, 2);
        }
    }

    function _put(uint256[3] memory b, uint256 p, uint256 state) internal pure {
        b[p >> 7] |= state << ((p & 127) << 1);
    }
}
