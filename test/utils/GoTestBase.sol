// SPDX-License-Identifier: GPL-3.0
pragma solidity ^0.8.39;

import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {Test} from "forge-std/Test.sol";
import {Go} from "../../src/Go.sol";

/**
 * @title GoTestBase
 * @notice Players, board fixtures and actions shared by the test contracts.
 *         Boards use the packed layout of `Go`: 2 bits per intersection, 128
 *         intersections per word.
 */
abstract contract GoTestBase is Test {
    uint256 constant WIDTH = 19;
    uint256 constant BOARD_SIZE = 361;
    uint256 constant MOVE_TIME_LIMIT = 3 days;
    uint256 constant KOMI_X2 = 15;

    /// @dev Just above the most expensive move found, of 2.3M gas
    uint256 constant PLAY_GAS_CEILING = 2_500_000;
    /// @dev Just above the most expensive scoring pass found, of 5.0M gas
    uint256 constant SCORING_GAS_CEILING = 5_500_000;

    uint8 constant EMPTY = 0;
    uint8 constant BLACK = 1;
    uint8 constant WHITE = 2;

    address black = makeAddr("black");
    address white = makeAddr("white");
    Go implementation = new Go();

    /// @dev A game behind a minimal proxy, as created by GoFactory.
    function _newGame() internal returns (Go go) {
        go = Go(Clones.clone(address(implementation)));
        go.initialize(black, white, Go.Options({moveTimeLimit: MOVE_TIME_LIMIT, komiX2: KOMI_X2, handicap: 0}));
    }

    function _cool(Go go) internal {
        vm.cool(address(go));
        vm.cool(address(implementation));
    }

    /// @dev A new game whose board, in storage slots 0 to 2, is set to `b`.
    function _gameWith(uint256[3] memory b) internal returns (Go go) {
        go = _newGame();
        for (uint256 i; i < 3; i++) {
            vm.store(address(go), bytes32(i), bytes32(b[i]));
        }
        for (uint256 p; p < BOARD_SIZE; p += 40) {
            assertEq(go.stateAt(p % WIDTH, p / WIDTH), _at(b, p), "board layout");
        }
    }

    function _play(Go go, uint256 x, uint256 y) internal {
        vm.prank(go.turn());
        go.play(x, y);
    }

    function _pass(Go go) internal {
        vm.prank(go.turn());
        go.pass();
    }

    /// @dev Tries to play at `p` and returns the gas used, with cold storage and
    ///      the base and calldata costs, as in a transaction of its own.
    ///      Refunds are ignored: the gas limit has to cover them.
    function _tryPlay(Go go, uint256 p) internal returns (bool played, uint256 gasUsed) {
        address player = go.turn();
        bytes memory data = abi.encodeCall(go.play, (p % WIDTH, p / WIDTH));
        _cool(go);
        vm.prank(player);
        uint256 gasBefore = gasleft();
        (played,) = address(go).call(data);
        gasUsed = gasBefore - gasleft() + 21_400;
    }

    /// @dev Passes twice and returns the gas of the second pass, with cold
    ///      storage and the 21,000 base cost, as in a transaction of its own.
    function _secondPassGas(Go go) internal returns (uint256) {
        _pass(go);
        address player = go.turn();
        _cool(go);
        vm.prank(player);
        uint256 gasBefore = gasleft();
        go.pass();
        return gasBefore - gasleft() + 21_000;
    }

    /// @dev Plays random moves that don't fill a point surrounded by the
    ///      player's own stones, until neither player has one left and both
    ///      pass. Returns the gas of the most expensive move.
    function _playUntilFull(Go go, uint256 seed) internal returns (uint256 maxGas) {
        while (go.phase() == Go.Phase.Playing) {
            require(go.moveCount() < 2000, "endless game");
            uint256[3] memory b = _board(go);
            uint256 me = go.turn() == black ? BLACK : WHITE;
            uint256 start = uint256(keccak256(abi.encode(seed, go.moveCount()))) % BOARD_SIZE;
            bool played;
            for (uint256 i; i < BOARD_SIZE && !played; i++) {
                // 100 and 361 are coprime, so every point is visited once.
                uint256 p = (start + 100 * i) % BOARD_SIZE;
                if (_at(b, p) == EMPTY && !_isSurrounded(b, p, me)) {
                    uint256 gasUsed;
                    (played, gasUsed) = _tryPlay(go, p);
                    if (played && gasUsed > maxGas) maxGas = gasUsed;
                }
            }
            if (!played) _pass(go);
        }
    }

    function _isSurrounded(uint256[3] memory b, uint256 p, uint256 color) internal pure returns (bool) {
        return (p % WIDTH == 0 || _at(b, p - 1) == color) && (p % WIDTH == WIDTH - 1 || _at(b, p + 1) == color)
            && (p < WIDTH || _at(b, p - WIDTH) == color) && (p + WIDTH >= BOARD_SIZE || _at(b, p + WIDTH) == color);
    }

    function _board(Go go) internal view returns (uint256[3] memory b) {
        for (uint256 i; i < 3; i++) {
            b[i] = uint256(vm.load(address(go), bytes32(i)));
        }
    }

    /// @dev Stones of random colors on about `density` percent of the points.
    function _scattered(uint256 seed, uint256 density) internal pure returns (uint256[3] memory b) {
        for (uint256 p; p < BOARD_SIZE; p++) {
            uint256 r = uint256(keccak256(abi.encode(seed, p)));
            if (r % 100 < density) _put(b, p, 1 + ((r >> 128) & 1));
        }
    }

    /// @dev Reads a board drawn with one string per row: X is Black, O is White.
    function _parse(string[19] memory rows) internal pure returns (uint256[3] memory b) {
        for (uint256 y; y < WIDTH; y++) {
            bytes memory row = bytes(rows[y]);
            require(row.length == WIDTH, "row length");
            for (uint256 x; x < WIDTH; x++) {
                if (row[x] == "X") _put(b, y * WIDTH + x, BLACK);
                else if (row[x] == "O") _put(b, y * WIDTH + x, WHITE);
                else require(row[x] == ".", "unknown symbol");
            }
        }
    }

    function _at(uint256[3] memory b, uint256 p) internal pure returns (uint256) {
        return (b[p >> 7] >> ((p & 127) << 1)) & 3;
    }

    function _put(uint256[3] memory b, uint256 p, uint256 state) internal pure {
        uint256 shift = (p & 127) << 1;
        b[p >> 7] = (b[p >> 7] & ~(uint256(3) << shift)) | (state << shift);
    }
}
