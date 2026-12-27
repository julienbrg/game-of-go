// SPDX-License-Identifier: GPL-3.0
pragma solidity ^0.8.39;

import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {Go} from "./Go.sol";

/**
 * @title GoFactory
 * @notice Lets a player open a game of Go and an opponent join it, and keeps
 *         track of every game. Both players agree to a game before it starts:
 *         the opener by opening it, the opponent by joining it.
 *
 *         - The opener picks their color and the options of the game, and
 *           leaves it open to anyone or to a given opponent. Nothing about an
 *           open game can be changed; the opener can only withdraw it.
 *         - An open game doesn't expire. Once someone joins, the game starts,
 *           and so does the clock of the player who moves first.
 *
 * @dev Each game is a minimal proxy (ERC-1167) to a single Go implementation,
 *      created and initialized when the opponent joins.
 */
contract GoFactory {
    // ---------------------------------------------------------------------
    // Errors
    // ---------------------------------------------------------------------

    error NoSuchGame();
    error GameNotOpen();
    error NotTheOpener();
    error ReservedForAnotherPlayer();
    error CannotPlayYourself();

    // ---------------------------------------------------------------------
    // Types
    // ---------------------------------------------------------------------

    enum Status {
        Open,
        Started,
        Withdrawn
    }

    /// @dev A game, as opened. `opponent` is the zero address while the game is
    ///      open to anyone, then whoever joined. `go` is set once it has started.
    ///      Options are described in Go.Options.
    struct Game {
        address opener;
        uint32 moveTimeLimit;
        uint8 komiX2;
        uint8 handicap;
        bool openerIsBlack;
        Status status;
        address opponent;
        Go go;
    }

    // ---------------------------------------------------------------------
    // Storage
    // ---------------------------------------------------------------------

    /// @notice The contract every game is a minimal proxy to
    Go public immutable implementation;

    /// @dev Every game ever opened. The id of a game is its index.
    Game[] private games;

    /// @dev Ids of the games each player opened or joined. Being named as the
    ///      opponent is not enough, so nobody can add to another player's list.
    mapping(address => uint256[]) private gameIdsOf;

    // ---------------------------------------------------------------------
    // Events
    // ---------------------------------------------------------------------

    event GameOpened(
        uint256 indexed id, address indexed opener, address indexed opponent, bool openerIsBlack, Go.Options options
    );
    event GameWithdrawn(uint256 indexed id);
    event GameStarted(uint256 indexed id, address indexed black, address indexed white, Go go);

    // ---------------------------------------------------------------------
    // Constructor
    // ---------------------------------------------------------------------

    constructor() {
        implementation = new Go();
    }

    // ---------------------------------------------------------------------
    // Player actions
    // ---------------------------------------------------------------------

    /**
     * @notice Open a game for `opponent`, or for anyone if it is the zero
     *         address. Reverts if the options are invalid.
     */
    function openGame(address opponent, bool asBlack, Go.Options calldata options) external returns (uint256 id) {
        if (opponent == msg.sender) revert CannotPlayYourself();
        implementation.checkOptions(options);

        id = games.length;
        // checkOptions() keeps each option far below the maximum of its type.
        // forge-lint: disable-start(unsafe-typecast)
        games.push(
            Game({
                opener: msg.sender,
                moveTimeLimit: uint32(options.moveTimeLimit),
                komiX2: uint8(options.komiX2),
                handicap: uint8(options.handicap),
                openerIsBlack: asBlack,
                status: Status.Open,
                opponent: opponent,
                go: Go(address(0))
            })
        );
        // forge-lint: disable-end(unsafe-typecast)
        gameIdsOf[msg.sender].push(id);

        emit GameOpened(id, msg.sender, opponent, asBlack, options);
    }

    /**
     * @notice Withdraw a game nobody has joined yet. Only for its opener.
     */
    function withdrawGame(uint256 id) external {
        Game storage game = _openGame(id);
        if (msg.sender != game.opener) revert NotTheOpener();

        game.status = Status.Withdrawn;
        emit GameWithdrawn(id);
    }

    /**
     * @notice Join an open game, which starts it, and the clock of the player
     *         who moves first with it.
     */
    function joinGame(uint256 id) external returns (Go go) {
        Game storage game = _openGame(id);
        Game memory terms = game;
        if (msg.sender == terms.opener) revert CannotPlayYourself();
        if (terms.opponent != address(0) && msg.sender != terms.opponent) revert ReservedForAnotherPlayer();

        go = Go(Clones.clone(address(implementation)));
        game.status = Status.Started;
        game.opponent = msg.sender;
        game.go = go;
        gameIdsOf[msg.sender].push(id);

        (address black, address white) = terms.openerIsBlack ? (terms.opener, msg.sender) : (msg.sender, terms.opener);
        emit GameStarted(id, black, white, go);
        go.initialize(
            black,
            white,
            Go.Options({moveTimeLimit: terms.moveTimeLimit, komiX2: terms.komiX2, handicap: terms.handicap})
        );
    }

    // ---------------------------------------------------------------------
    // Views
    // ---------------------------------------------------------------------

    /// @notice Number of games ever opened, whatever their status. Ids go from
    ///         0 to one less.
    function gameCount() external view returns (uint256) {
        return games.length;
    }

    /// @notice Number of games `player` opened or joined
    function gameCountOf(address player) external view returns (uint256) {
        return gameIdsOf[player].length;
    }

    /// @notice The game with the given id
    function getGame(uint256 id) external view returns (Game memory) {
        if (id >= games.length) revert NoSuchGame();
        return games[id];
    }

    /**
     * @notice Up to `limit` games, oldest first, starting with id `offset`:
     *         the id of `page[i]` is `offset + i`. Empty past the last game.
     */
    function getGames(uint256 offset, uint256 limit) external view returns (Game[] memory page) {
        page = new Game[](_pageSize(games.length, offset, limit));
        for (uint256 i; i < page.length; i++) {
            page[i] = games[offset + i];
        }
    }

    /**
     * @notice Up to `limit` of the games `player` opened or joined, in that
     *         order, skipping the first `offset`, with their ids. Games opened
     *         for `player` by others are not listed until `player` joins them:
     *         look for GameOpened events naming them as the opponent.
     */
    function getGamesOf(address player, uint256 offset, uint256 limit)
        external
        view
        returns (uint256[] memory ids, Game[] memory page)
    {
        uint256[] storage all = gameIdsOf[player];
        ids = new uint256[](_pageSize(all.length, offset, limit));
        page = new Game[](ids.length);
        for (uint256 i; i < ids.length; i++) {
            ids[i] = all[offset + i];
            page[i] = games[ids[i]];
        }
    }

    // ---------------------------------------------------------------------
    // Internal helpers
    // ---------------------------------------------------------------------

    /// @dev Reverts unless the game exists and is still open.
    function _openGame(uint256 id) private view returns (Game storage game) {
        if (id >= games.length) revert NoSuchGame();
        game = games[id];
        if (game.status != Status.Open) revert GameNotOpen();
    }

    /// @dev Number of items from `offset` on, capped at `limit`.
    function _pageSize(uint256 total, uint256 offset, uint256 limit) private pure returns (uint256) {
        if (offset >= total) return 0;
        uint256 left = total - offset;
        return limit < left ? limit : left;
    }
}
