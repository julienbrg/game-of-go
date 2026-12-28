// SPDX-License-Identifier: GPL-3.0
pragma solidity ^0.8.39;

import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";

/**
 * @title Go
 * @notice A complete, rules-enforcing implementation of the game of Go (19x19)
 *         with automatic dead-stone determination at the end of the game,
 *         mirroring common play: the "server" proposes which stones are dead,
 *         players confirm (or simply do nothing), and disagreement is settled
 *         on the board.
 *
 *         Core rules, based on Tromp-Taylor (https://tromp.github.io/go.html)
 *         with the differences listed below:
 *         - Black moves first, players alternate; passing is allowed.
 *         - In a handicap game, Black starts with 2 to 9 stones on the
 *           traditional star points and White moves first. White gets no
 *           compensation for them other than the komi chosen for the game.
 *         - A move places a stone on an empty point; opposing groups left
 *           without liberties are removed first, then the played stone's own
 *           group must have a liberty (suicide is forbidden).
 *         - Each move has a time limit, set per game. Once it has elapsed,
 *           anyone may end the game in favor of the player who was waiting;
 *           until someone does, a late move still counts.
 *         - Positional superko: no move may recreate any previous whole-board
 *           position (subsumes the simple ko rule).
 *
 *         End of game and scoring:
 *         - Two consecutive passes end play and enter the SCORING phase.
 *         - The contract runs a deterministic dead-stone analysis (Bouzy
 *           5/21 dilation-erosion influence): chains sitting in opponent
 *           influence are marked dead. It removes them and computes an area
 *           score (stones + empty regions bordered exclusively by one color)
 *           plus komi for White, set per game. Equal scores are a draw.
 *         - Either player may ACCEPT the verdict; both acceptances finalize
 *           immediately. Once SCORING_WINDOW has elapsed, anyone may finalize
 *           the verdict; until someone does, a late dispute still counts.
 *         - Either player may DISPUTE the verdict, but only one dispute is
 *           possible per game: play resumes with the disputer to move. When
 *           the game next ends by two passes, the board is scored exactly as
 *           it stands (no removals) — i.e., the dispute is settled the way
 *           humans settle it: by capturing. This guarantees termination even
 *           in positions (such as seki) that the analysis can misjudge.
 *         - Either player may resign at any time before the game is finished.
 *         - Either player may offer to cancel the game or call it a draw; it
 *           ends if the opponent accepts before the next move, pass or dispute.
 *
 *         Differences from Tromp-Taylor:
 *         - Suicide is forbidden. Tromp-Taylor allows it.
 *         - Dead stones are removed automatically. Tromp-Taylor scores the
 *           board as it stands, or, in an optional amendment, lets the players
 *           agree on which points to empty after two consecutive passes. Here
 *           they can't choose the stones, and a verdict nobody disputes can be
 *           finalized without their agreement.
 *         - After a dispute, the disputer moves next even if they passed last,
 *           and the next two consecutive passes always end the game as it
 *           stands. In the amendment, turns keep alternating, and it takes four
 *           consecutive passes to end the game without an agreement.
 *         - Handicap stones have fixed places. In Tromp-Taylor, they are
 *           consecutive moves that Black plays anywhere.
 *         - A game can also end by timeout, resignation or agreement, which
 *           Tromp-Taylor doesn't cover.
 *         Komi is not a difference: Tromp-Taylor allows it by prior agreement.
 *
 * @dev The board is packed into three uint256 words (2 bits per point).
 *      All rule processing (flood fills, captures, influence, scoring) runs
 *      on in-memory copies; a move costs a fixed 3 SLOADs + 3 SSTOREs of
 *      board state regardless of complexity.
 *
 *      Each game is a minimal proxy to a single deployment of this contract,
 *      which is not a game itself. The proxy must be initialized in the
 *      transaction that creates it, as GoFactory does.
 */
contract Go is Initializable {
    // ---------------------------------------------------------------------
    // Errors
    // ---------------------------------------------------------------------

    error NotAPlayer();
    error NotYourTurn();
    error GameNotActive();
    error NotInScoringPhase();
    error ScoringWindowStillOpen();
    error MoveTimeNotElapsed();
    error OffBoard();
    error Occupied();
    error SuicideForbidden();
    error KoViolation();
    error NoSuchOffer();

    // ---------------------------------------------------------------------
    // Constants
    // ---------------------------------------------------------------------

    /// @notice Board width/height
    uint256 public constant WIDTH = 19;
    /// @notice Total number of intersections
    uint256 public constant BOARD_SIZE = WIDTH * WIDTH; // 361
    /// @notice Highest komi a game can be created with, in half-points (50 points)
    uint256 public constant MAX_KOMI_X2 = 100;
    /// @notice Most handicap stones a game can be created with
    uint256 public constant MAX_HANDICAP = 9;
    /// @notice Time players have to accept or dispute the automatic verdict
    uint256 public constant SCORING_WINDOW = 24 hours;
    /// @notice Shortest time limit per move a game can be created with
    uint256 public constant MIN_MOVE_TIME_LIMIT = 5 minutes;
    /// @notice Longest time limit per move a game can be created with
    uint256 public constant MAX_MOVE_TIME_LIMIT = 30 days;

    /// @dev Bouzy influence parameters (5 dilations, 21 erosions, seed 32)
    uint256 private constant INFLUENCE_SEED = 32;
    uint256 private constant DILATIONS = 5;
    uint256 private constant EROSIONS = 21;

    /// @dev The influence map packs each board row in one word: 19 lanes of 13
    ///      bits, each holding a value plus LANE_ZERO. Dilation reaches at most
    ///      32 + 5 * 4 = 52 in magnitude and erosion only moves values towards
    ///      or just past zero, so a lane can neither overflow nor borrow.
    uint256 private constant LANE_BITS = 13;
    uint256 private constant LANE_MASK = (1 << LANE_BITS) - 1;
    uint256 private constant LANE_ZERO = 1024;
    /// @dev The value 1 in each of the 19 lanes
    uint256 private constant ONES = ((1 << (LANE_BITS * WIDTH)) - 1) / LANE_MASK;

    uint8 private constant EMPTY = 0;
    uint8 private constant BLACK = 1;
    uint8 private constant WHITE = 2;

    // ---------------------------------------------------------------------
    // Types
    // ---------------------------------------------------------------------

    enum Phase {
        Playing,
        Scoring,
        Finished
    }

    enum Result {
        None,
        BlackWins,
        WhiteWins,
        Draw,
        Canceled
    }

    enum EndReason {
        None,
        Score,
        Resignation,
        Timeout,
        Agreement
    }

    enum Offer {
        None,
        Cancel,
        Draw
    }

    enum MoveError {
        None,
        Occupied,
        Suicide,
        Ko
    }

    /// @dev Settings of a game: time limit per move in seconds, komi in
    ///      half-points, and handicap stones (0, or 2 to MAX_HANDICAP)
    struct Options {
        uint256 moveTimeLimit;
        uint256 komiX2;
        uint256 handicap;
    }

    /// @dev Return value of getGameState()
    struct GameState {
        uint8[361] cells;
        address currentTurn;
        Phase currentPhase;
        Result finalResult;
        uint256 whiteStonesCaptured;
        uint256 blackStonesCaptured;
        uint256 moves;
        bool previousMoveWasPass;
        bool wasDisputed;
        uint256 deadline;
        EndReason reason;
        uint256 turnDeadline;
        Offer blackOffer;
        Offer whiteOffer;
    }

    /// @dev Return value of getScoringState()
    struct ScoringState {
        int256 blackX2;
        int256 whiteX2;
        bool[361] dead;
        bool acceptedByBlack;
        bool acceptedByWhite;
        uint256 deadline;
    }

    // ---------------------------------------------------------------------
    // Storage
    // ---------------------------------------------------------------------

    /// @dev Packed board: 2 bits per intersection, 128 intersections per word
    uint256[3] private board;

    /// @notice Address playing Black (moves first, unless there is a handicap)
    address public black;
    /// @notice Time a player has to play or pass, in seconds
    uint32 public moveTimeLimit;
    /// @notice Komi awarded to White, in half-points (15 = 7.5 points)
    uint8 public komiX2;
    /// @notice Black stones on the board at the start (White moves first if any)
    uint8 public handicap;
    /// @notice Address playing White
    address public white;

    /// @notice Player to move (meaningful while phase == Playing)
    address public turn;
    /// @notice Current phase of the game
    Phase public phase;
    /// @notice Final result of the game
    Result public result;
    /// @notice How the game ended (None until it is finished)
    EndReason public endReason;
    /// @notice True once a scoring verdict has been disputed (once per game)
    bool public disputed;
    /// @notice Time the player to move has to act by (0 unless phase == Playing)
    uint40 public turnDeadline;
    /// @notice Black's standing offer to end the game without a winner
    Offer public blackOffer;
    /// @notice White's standing offer to end the game without a winner
    Offer public whiteOffer;

    /// @notice Total moves made (plays and passes)
    uint256 public moveCount;
    /// @notice White stones captured by Black during play
    uint256 public capturedByBlack;
    /// @notice Black stones captured by White during play
    uint256 public capturedByWhite;
    /// @dev True if the previous action was a pass (two in a row end play)
    bool public lastMoveWasPass;

    /// @notice Proposed Black score in half-points (set on entering Scoring)
    int256 public proposedBlackScoreX2;
    /// @notice Proposed White score in half-points, komi included
    int256 public proposedWhiteScoreX2;
    /// @notice Deadline after which the proposed verdict may be finalized
    uint256 public scoringDeadline;
    /// @notice Whether Black has accepted the current verdict
    bool public blackAccepted;
    /// @notice Whether White has accepted the current verdict
    bool public whiteAccepted;
    /// @dev Bitmask (361 bits over two words) of stones marked dead
    uint256[2] private deadMask;

    /// @notice Final Black score in half-points, set at game end
    int256 public blackScoreX2;
    /// @notice Final White score in half-points (komi included), set at game end
    int256 public whiteScoreX2;

    /// @dev Every whole-board position ever reached (positional superko)
    mapping(bytes32 => bool) private seenPositions;

    // ---------------------------------------------------------------------
    // Events
    // ---------------------------------------------------------------------

    event GameStarted(address indexed black, address indexed white);
    event TurnStarted(address indexed player, uint256 deadline);
    event Move(address indexed player, uint256 x, uint256 y, uint256 moveNumber);
    event Pass(address indexed player, uint256 moveNumber);
    event Capture(address indexed player, uint256 count);
    event ScoreProposed(int256 blackScoreX2, int256 whiteScoreX2, uint256 stonesMarkedDead, uint256 deadline);
    event ScoreAccepted(address indexed player);
    event ScoreDisputed(address indexed player);
    event Resigned(address indexed player);
    event OfferMade(address indexed player, Offer kind);
    event OfferWithdrawn(address indexed player);
    event OfferAccepted(address indexed player, Offer kind);
    event GameEnded(Result result, EndReason reason, int256 blackScoreX2, int256 whiteScoreX2);

    // ---------------------------------------------------------------------
    // Creation
    // ---------------------------------------------------------------------

    /// @dev Locks the implementation: it can't be initialized, and as a
    ///      finished game it can't be played or timed out either.
    constructor() {
        _disableInitializers();
        phase = Phase.Finished;
    }

    /**
     * @notice Start the game and the clock of the player who moves first. Can
     *         only be called once. Nothing here checks that the players agreed
     *         to the game: that is up to the caller, such as GoFactory.
     */
    function initialize(address _black, address _white, Options calldata options) external initializer {
        require(_black != address(0) && _white != address(0), "zero address");
        require(_black != _white, "players must differ");
        checkOptions(options);

        black = _black;
        white = _white;
        // checkOptions() keeps each of these far below the maximum of its type.
        // forge-lint: disable-start(unsafe-typecast)
        moveTimeLimit = uint32(options.moveTimeLimit);
        komiX2 = uint8(options.komiX2);
        handicap = uint8(options.handicap);
        // forge-lint: disable-end(unsafe-typecast)

        // Register the starting position so no move may ever recreate it.
        uint256[3] memory b = _startingBoard(options.handicap);
        board = b;
        seenPositions[_hashBoard(b)] = true;

        emit GameStarted(_black, _white);
        _startTurn(options.handicap == 0 ? _black : _white);
    }

    /**
     * @notice Reverts if a game can't be created with these options.
     */
    function checkOptions(Options calldata options) public pure {
        require(
            options.moveTimeLimit >= MIN_MOVE_TIME_LIMIT && options.moveTimeLimit <= MAX_MOVE_TIME_LIMIT,
            "move time limit out of range"
        );
        require(options.komiX2 <= MAX_KOMI_X2, "komi out of range");
        require(options.handicap != 1 && options.handicap <= MAX_HANDICAP, "handicap out of range");
    }

    // ---------------------------------------------------------------------
    // Player actions — play
    // ---------------------------------------------------------------------

    /**
     * @notice Place a stone at (x, y). Reverts if the move is illegal.
     */
    function play(uint256 x, uint256 y) external {
        _requireOnMove();
        if (x >= WIDTH || y >= WIDTH) revert OffBoard();

        uint8 me = msg.sender == black ? BLACK : WHITE;
        uint256 pos = y * WIDTH + x;

        (uint256[3] memory b, uint256 captured, bytes32 newHash, MoveError err) = _evaluateMove(pos, me);

        if (err == MoveError.Occupied) revert Occupied();
        if (err == MoveError.Suicide) revert SuicideForbidden();
        if (err == MoveError.Ko) revert KoViolation();

        seenPositions[newHash] = true;
        board = b;

        if (captured > 0) {
            if (me == BLACK) {
                capturedByBlack += captured;
            } else {
                capturedByWhite += captured;
            }
            emit Capture(msg.sender, captured);
        }

        lastMoveWasPass = false;
        moveCount++;
        emit Move(msg.sender, x, y, moveCount);
        _startTurn(msg.sender == black ? white : black);
    }

    /**
     * @notice Pass the turn. Two consecutive passes end play. On the first
     *         ending, the contract proposes a scored verdict with dead stones
     *         removed automatically. If that verdict was previously disputed,
     *         the game instead ends scored exactly as the board stands.
     */
    function pass() external {
        _requireOnMove();

        moveCount++;
        emit Pass(msg.sender, moveCount);

        if (lastMoveWasPass) {
            if (disputed) {
                _finishAsIs();
            } else {
                _proposeScore();
            }
        } else {
            lastMoveWasPass = true;
            _startTurn(msg.sender == black ? white : black);
        }
    }

    /**
     * @notice Resign the game. Allowed at any time before the game finishes,
     *         even when it is not the caller's turn.
     */
    function resign() external {
        _requirePlayerInGame();

        emit Resigned(msg.sender);
        _endGame(msg.sender == black ? Result.WhiteWins : Result.BlackWins, EndReason.Resignation);
    }

    /**
     * @notice End the game in favor of the player who is waiting, once the
     *         player to move has run out of time. Callable by anyone. A late
     *         move or pass still counts as long as nobody has called this.
     */
    function claimTimeout() external {
        if (phase != Phase.Playing) revert GameNotActive();
        if (block.timestamp <= turnDeadline) revert MoveTimeNotElapsed();
        _endGame(turn == black ? Result.WhiteWins : Result.BlackWins, EndReason.Timeout);
    }

    // ---------------------------------------------------------------------
    // Player actions — agreement
    // ---------------------------------------------------------------------

    /**
     * @notice Offer the opponent to cancel the game or call it a draw. Allowed
     *         at any time before the game finishes, even when it is not the
     *         caller's turn. Replaces the caller's previous offer, and lapses
     *         on the next move, pass or dispute by either player. The move
     *         clock keeps running.
     */
    function makeOffer(Offer kind) external {
        _requirePlayerInGame();
        if (kind == Offer.None) revert NoSuchOffer();

        _setOffer(kind);
        emit OfferMade(msg.sender, kind);
    }

    /**
     * @notice Withdraw the caller's standing offer.
     */
    function withdrawOffer() external {
        _requirePlayerInGame();
        if ((msg.sender == black ? blackOffer : whiteOffer) == Offer.None) revert NoSuchOffer();

        _setOffer(Offer.None);
        emit OfferWithdrawn(msg.sender);
    }

    /**
     * @notice Accept the opponent's standing offer, which ends the game
     *         without a winner. Reverts unless the offer is of the given kind,
     *         so that it can't be swapped for another before being accepted.
     *         Like a late move, an acceptance past the turn or scoring deadline
     *         still counts until someone ends the game.
     */
    function acceptOffer(Offer kind) external {
        _requirePlayerInGame();
        Offer standing = msg.sender == black ? whiteOffer : blackOffer;
        if (kind == Offer.None || kind != standing) revert NoSuchOffer();

        emit OfferAccepted(msg.sender, kind);
        _endGame(kind == Offer.Draw ? Result.Draw : Result.Canceled, EndReason.Agreement);
    }

    // ---------------------------------------------------------------------
    // Player actions — scoring phase
    // ---------------------------------------------------------------------

    /**
     * @notice Accept the proposed verdict. When both players accept, the
     *         game finalizes immediately with the marked stones removed.
     */
    function acceptScore() external {
        if (phase != Phase.Scoring) revert NotInScoringPhase();
        if (msg.sender != black && msg.sender != white) revert NotAPlayer();

        if (msg.sender == black) blackAccepted = true;
        else whiteAccepted = true;

        emit ScoreAccepted(msg.sender);

        if (blackAccepted && whiteAccepted) {
            _finalizeProposal();
        }
    }

    /**
     * @notice Finalize the proposed verdict after the scoring window has
     *         elapsed without a dispute. Callable by anyone.
     */
    function finalizeScore() external {
        if (phase != Phase.Scoring) revert NotInScoringPhase();
        if (block.timestamp <= scoringDeadline) revert ScoringWindowStillOpen();
        _finalizeProposal();
    }

    /**
     * @notice Reject the proposed verdict and resume play, with the disputer
     *         to move and a new move clock. Only one dispute is possible per
     *         game: when the game next ends by two passes it is scored exactly
     *         as the board stands, so contested stones must actually be
     *         captured.
     */
    function disputeScore() external {
        if (phase != Phase.Scoring) revert NotInScoringPhase();
        if (msg.sender != black && msg.sender != white) revert NotAPlayer();

        disputed = true;
        blackAccepted = false;
        whiteAccepted = false;
        proposedBlackScoreX2 = 0;
        proposedWhiteScoreX2 = 0;
        scoringDeadline = 0;
        delete deadMask;
        lastMoveWasPass = false;
        phase = Phase.Playing;

        emit ScoreDisputed(msg.sender);
        _startTurn(msg.sender);
    }

    // ---------------------------------------------------------------------
    // Views
    // ---------------------------------------------------------------------

    /**
     * @notice Whether placing a stone at (x, y) would be legal for the player
     *         currently on move.
     */
    function isLegalMove(uint256 x, uint256 y) external view returns (bool) {
        if (phase != Phase.Playing || x >= WIDTH || y >= WIDTH) return false;
        uint8 me = turn == black ? BLACK : WHITE;
        (,,, MoveError err) = _evaluateMove(y * WIDTH + x, me);
        return err == MoveError.None;
    }

    /**
     * @notice The state of the intersection at (x, y): 0 empty, 1 black, 2 white.
     */
    function stateAt(uint256 x, uint256 y) external view returns (uint8) {
        if (x >= WIDTH || y >= WIDTH) revert OffBoard();
        uint256[3] memory b = board;
        return _get(b, y * WIDTH + x);
    }

    /**
     * @notice Whether the stone at (x, y) is marked dead in the current
     *         scoring proposal.
     */
    function proposedDead(uint256 x, uint256 y) external view returns (bool) {
        if (x >= WIDTH || y >= WIDTH) revert OffBoard();
        uint256 pos = y * WIDTH + x;
        return (deadMask[pos >> 8] >> (pos & 255)) & 1 == 1;
    }

    /**
     * @notice The full board as a flat array indexed by y * 19 + x.
     */
    function getBoard() external view returns (uint8[361] memory cells) {
        uint256[3] memory b = board;
        for (uint256 p; p < BOARD_SIZE; p++) {
            cells[p] = _get(b, p);
        }
    }

    /**
     * @notice Area score of the current position as it stands (no removals),
     *         in half-points, komi included. Purely informational.
     */
    function currentScore() external view returns (int256 blackX2, int256 whiteX2) {
        uint256[3] memory b = board;
        (uint256 blackArea, uint256 whiteArea) = _scoreArea(b);
        return (int256(blackArea * 2), int256(whiteArea * 2 + komiX2));
    }

    /**
     * @notice Aggregate game state for frontends.
     */
    function getGameState() external view returns (GameState memory state) {
        uint256[3] memory b = board;
        for (uint256 p; p < BOARD_SIZE; p++) {
            state.cells[p] = _get(b, p);
        }
        state.currentTurn = turn;
        state.currentPhase = phase;
        state.finalResult = result;
        state.whiteStonesCaptured = capturedByBlack;
        state.blackStonesCaptured = capturedByWhite;
        state.moves = moveCount;
        state.previousMoveWasPass = lastMoveWasPass;
        state.wasDisputed = disputed;
        state.deadline = scoringDeadline;
        state.reason = endReason;
        state.turnDeadline = turnDeadline;
        state.blackOffer = blackOffer;
        state.whiteOffer = whiteOffer;
    }

    /**
     * @notice The scoring proposal for frontends: proposed scores in
     *         half-points (komi included for White), stones marked dead
     *         (indexed by y * 19 + x), acceptances and the deadline to dispute.
     *         Only a live proposal while phase == Scoring. Before that, and
     *         from a dispute on, every field is zero. A game that finishes
     *         without a dispute keeps its last proposal, even when it ended
     *         by resignation or agreement: read the outcome from result(),
     *         blackScoreX2() and whiteScoreX2() instead.
     */
    function getScoringState() external view returns (ScoringState memory state) {
        uint256[2] memory mask = deadMask;
        for (uint256 p; p < BOARD_SIZE; p++) {
            state.dead[p] = (mask[p >> 8] >> (p & 255)) & 1 == 1;
        }
        state.blackX2 = proposedBlackScoreX2;
        state.whiteX2 = proposedWhiteScoreX2;
        state.acceptedByBlack = blackAccepted;
        state.acceptedByWhite = whiteAccepted;
        state.deadline = scoringDeadline;
    }

    // ---------------------------------------------------------------------
    // Core rules engine
    // ---------------------------------------------------------------------

    /**
     * @dev Simulates placing a stone of color `me` at `pos`: resolves
     *      captures, checks suicide, checks positional superko.
     */
    function _evaluateMove(uint256 pos, uint8 me)
        private
        view
        returns (uint256[3] memory b, uint256 captured, bytes32 newHash, MoveError err)
    {
        b = board;

        if (_get(b, pos) != EMPTY) {
            return (b, 0, bytes32(0), MoveError.Occupied);
        }

        uint8 opp = me == BLACK ? WHITE : BLACK;
        _set(b, pos, me);

        for (uint256 nb = _neighbors(pos); nb != 0; nb >>= 16) {
            uint256 n = (nb & 0xffff) - 1;
            if (_get(b, n) == opp && !_hasLiberty(b, n)) {
                captured += _removeGroup(b, n);
            }
        }

        if (captured == 0 && !_hasLiberty(b, pos)) {
            return (b, 0, bytes32(0), MoveError.Suicide);
        }

        newHash = _hashBoard(b);
        if (seenPositions[newHash]) {
            return (b, captured, newHash, MoveError.Ko);
        }

        return (b, captured, newHash, MoveError.None);
    }

    /**
     * @dev True if the group containing the stone at `start` has a liberty.
     */
    function _hasLiberty(uint256[3] memory b, uint256 start) private pure returns (bool) {
        uint8 color = _get(b, start);
        bool[BOARD_SIZE] memory visited;
        uint256[BOARD_SIZE] memory stack;
        uint256 top;

        stack[top++] = start;
        visited[start] = true;

        while (top > 0) {
            uint256 cur = stack[--top];
            for (uint256 nb = _neighbors(cur); nb != 0; nb >>= 16) {
                uint256 n = (nb & 0xffff) - 1;
                uint8 s = _get(b, n);
                if (s == EMPTY) {
                    return true;
                }
                if (s == color && !visited[n]) {
                    visited[n] = true;
                    stack[top++] = n;
                }
            }
        }
        return false;
    }

    /**
     * @dev Removes the group containing `start` from the in-memory board.
     */
    function _removeGroup(uint256[3] memory b, uint256 start) private pure returns (uint256 removed) {
        uint8 color = _get(b, start);
        uint256[BOARD_SIZE] memory stack;
        uint256 top;

        stack[top++] = start;
        _set(b, start, EMPTY);
        removed = 1;

        while (top > 0) {
            uint256 cur = stack[--top];
            for (uint256 nb = _neighbors(cur); nb != 0; nb >>= 16) {
                uint256 n = (nb & 0xffff) - 1;
                if (_get(b, n) == color) {
                    _set(b, n, EMPTY);
                    removed++;
                    stack[top++] = n;
                }
            }
        }
    }

    // ---------------------------------------------------------------------
    // End of game: proposal, finalization, scoring
    // ---------------------------------------------------------------------

    /// @dev Enters the Scoring phase with an automatic dead-stone verdict.
    function _proposeScore() private {
        phase = Phase.Scoring;
        turnDeadline = 0;
        _clearOffers();
        scoringDeadline = block.timestamp + SCORING_WINDOW;

        uint256[3] memory b = board;
        (uint256[2] memory mask, uint256 removedCount) = _findDeadStones(b);
        deadMask = mask;

        _removeMasked(b, mask);
        (uint256 blackArea, uint256 whiteArea) = _scoreArea(b);

        proposedBlackScoreX2 = int256(blackArea * 2);
        proposedWhiteScoreX2 = int256(whiteArea * 2 + komiX2);

        emit ScoreProposed(proposedBlackScoreX2, proposedWhiteScoreX2, removedCount, scoringDeadline);
    }

    /// @dev Finalizes the proposed verdict: removes dead stones and records scores.
    function _finalizeProposal() private {
        uint256[3] memory b = board;
        _removeMasked(b, deadMask);
        board = b;

        _endScored(proposedBlackScoreX2, proposedWhiteScoreX2);
    }

    /// @dev Ends the game scored exactly as the board stands (post-dispute path).
    function _finishAsIs() private {
        uint256[3] memory b = board;
        (uint256 blackArea, uint256 whiteArea) = _scoreArea(b);

        _endScored(int256(blackArea * 2), int256(whiteArea * 2 + komiX2));
    }

    /// @dev Records the final scores and ends the game: the higher one wins,
    ///      and equal scores, possible with a whole-number komi, are a draw.
    function _endScored(int256 blackX2, int256 whiteX2) private {
        blackScoreX2 = blackX2;
        whiteScoreX2 = whiteX2;

        Result outcome = Result.Draw;
        if (blackX2 > whiteX2) outcome = Result.BlackWins;
        else if (whiteX2 > blackX2) outcome = Result.WhiteWins;
        _endGame(outcome, EndReason.Score);
    }

    /// @dev Records the outcome. Final scores must already be set.
    function _endGame(Result outcome, EndReason reason) private {
        phase = Phase.Finished;
        turnDeadline = 0;
        _clearOffers();
        result = outcome;
        endReason = reason;

        emit GameEnded(outcome, reason, blackScoreX2, whiteScoreX2);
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
            for (uint256 nb = _neighbors(cur); nb != 0; nb >>= 16) {
                uint256 n = (nb & 0xffff) - 1;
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

    // ---------------------------------------------------------------------
    // Dead-stone analysis (Bouzy dilation/erosion influence)
    // ---------------------------------------------------------------------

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

        uint256[WIDTH] memory infl2 = _influence(b1);
        removedCount += _resolveUncertain(b0, infl2, mask, uncertain);
    }

    /// @dev Pass 1: marks strictly opponent-signed chains dead in `mask` and
    ///      zero-sum chains in `uncertain`. Returns stones marked dead.
    function _classifyPass(uint256[3] memory b0, uint256[2] memory mask, uint256[2] memory uncertain)
        private
        pure
        returns (uint256 removedCount)
    {
        uint256[WIDTH] memory infl = _influence(b0);
        bool[BOARD_SIZE] memory visited;
        uint256[BOARD_SIZE] memory stack;

        for (uint256 p; p < BOARD_SIZE; p++) {
            uint8 s = _get(b0, p);
            if (s == EMPTY || visited[p]) continue;

            int256 sum = _chainInfluence(b0, infl, visited, stack, p);

            if ((s == BLACK && sum < 0) || (s == WHITE && sum > 0)) {
                removedCount += _markChain(b0, mask, stack, p);
            } else if (sum == 0) {
                _markChain(b0, uncertain, stack, p);
            }
        }
    }

    /// @dev Pass 2: resolves ambiguous chains against the reseeded field.
    function _resolveUncertain(
        uint256[3] memory b0,
        uint256[WIDTH] memory infl2,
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
                removedCount += _markChain(b0, mask, stack, p);
            }
        }
    }

    /// @dev Flood-fills the chain containing `start` and sums its influence.
    function _chainInfluence(
        uint256[3] memory work,
        uint256[WIDTH] memory infl,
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
            sum += int256((infl[cur / WIDTH] >> (cur % WIDTH * LANE_BITS)) & LANE_MASK) - int256(LANE_ZERO);
            for (uint256 nb = _neighbors(cur); nb != 0; nb >>= 16) {
                uint256 q = (nb & 0xffff) - 1;
                if (!visited[q] && _get(work, q) == color) {
                    visited[q] = true;
                    stack[top++] = q;
                }
            }
        }
    }

    /// @dev Sets the bit of every stone in the chain containing `start` in
    ///      `target`, without modifying the board. Returns the chain size.
    ///      `target` doubles as the visited set, so the chain must not be
    ///      marked in it yet; `stack` is scratch space shared between calls.
    function _markChain(uint256[3] memory b, uint256[2] memory target, uint256[BOARD_SIZE] memory stack, uint256 start)
        private
        pure
        returns (uint256 n)
    {
        uint8 color = _get(b, start);
        uint256 top;

        stack[top++] = start;
        target[start >> 8] |= uint256(1) << (start & 255);

        while (top > 0) {
            uint256 cur = stack[--top];
            n++;
            for (uint256 nb = _neighbors(cur); nb != 0; nb >>= 16) {
                uint256 q = (nb & 0xffff) - 1;
                uint256 bit = uint256(1) << (q & 255);
                if (target[q >> 8] & bit == 0 && _get(b, q) == color) {
                    target[q >> 8] |= bit;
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
     *      stones deep in enemy area end with the enemy's sign. Each sweep
     *      updates a whole row at a time (see LANE_BITS for the layout).
     */
    function _influence(uint256[3] memory b) private pure returns (uint256[WIDTH] memory rows) {
        unchecked {
            for (uint256 y; y < WIDTH; y++) {
                uint256 row = ONES * LANE_ZERO;
                for (uint256 x; x < WIDTH; x++) {
                    uint8 s = _get(b, y * WIDTH + x);
                    if (s == BLACK) row += INFLUENCE_SEED << (x * LANE_BITS);
                    else if (s == WHITE) row -= INFLUENCE_SEED << (x * LANE_BITS);
                }
                rows[y] = row;
            }

            for (uint256 i; i < DILATIONS; i++) {
                _dilate(rows);
            }
            for (uint256 i; i < EROSIONS; i++) {
                _erode(rows);
            }
        }
    }

    /// @dev One dilation: a point with no opposing neighbor gains one per
    ///      neighbor of its own sign (an empty point takes either sign).
    function _dilate(uint256[WIDTH] memory rows) private pure {
        unchecked {
            uint256 posAbove;
            uint256 negAbove;
            (uint256 pos, uint256 neg) = _signs(rows[0]);

            for (uint256 y; y < WIDTH; y++) {
                uint256 posBelow;
                uint256 negBelow;
                if (y + 1 < WIDTH) (posBelow, negBelow) = _signs(rows[y + 1]);

                uint256 posCount = _countNeighbors(posAbove, pos, posBelow);
                uint256 negCount = _countNeighbors(negAbove, neg, negBelow);

                // Lanes are gated by multiplying a 0/1 lane by 7, which covers
                // any count from 0 to 4.
                uint256 gains = (neg | _nonZero(negCount)) ^ ONES;
                uint256 loses = (pos | _nonZero(posCount)) ^ ONES;
                rows[y] = rows[y] + (posCount & (gains * 7)) - (negCount & (loses * 7));

                (posAbove, negAbove) = (pos, neg);
                (pos, neg) = (posBelow, negBelow);
            }
        }
    }

    /// @dev One erosion: a point moves towards zero, possibly past it, by one
    ///      per neighbor that is empty or of the opposite sign.
    function _erode(uint256[WIDTH] memory rows) private pure {
        unchecked {
            uint256 notPosAbove;
            uint256 notNegAbove;
            (uint256 pos, uint256 neg) = _signs(rows[0]);

            for (uint256 y; y < WIDTH; y++) {
                uint256 posBelow;
                uint256 negBelow;
                uint256 inside;
                if (y + 1 < WIDTH) {
                    (posBelow, negBelow) = _signs(rows[y + 1]);
                    inside = ONES;
                }

                uint256 notPosCount = _countNeighbors(notPosAbove, pos ^ ONES, posBelow ^ inside);
                uint256 notNegCount = _countNeighbors(notNegAbove, neg ^ ONES, negBelow ^ inside);
                rows[y] = rows[y] - (notPosCount & (pos * 7)) + (notNegCount & (neg * 7));

                (notPosAbove, notNegAbove) = (pos ^ ONES, neg ^ ONES);
                (pos, neg) = (posBelow, negBelow);
            }
        }
    }

    /// @dev Flags, as 0/1 lanes, the strictly positive and negative values.
    function _signs(uint256 row) private pure returns (uint256 pos, uint256 neg) {
        unchecked {
            // LANE_ZERO is bit 10: adding LANE_ZERO - 1 carries into bit 11
            // exactly when the value is above zero, and bit 10 of the lane
            // itself is clear exactly when the value is below zero.
            pos = ((row + ONES * (LANE_ZERO - 1)) >> 11) & ONES;
            neg = ((row >> 10) & ONES) ^ ONES;
        }
    }

    /// @dev Counts, for each lane, the flags set on its orthogonal neighbors.
    function _countNeighbors(uint256 above, uint256 flags, uint256 below) private pure returns (uint256) {
        unchecked {
            return above + below + ((flags << LANE_BITS) & ONES) + (flags >> LANE_BITS);
        }
    }

    /// @dev Flags, as 0/1 lanes, the counts (0 to 4) that are not zero.
    function _nonZero(uint256 counts) private pure returns (uint256) {
        unchecked {
            return ((counts + ONES * 7) >> 3) & ONES;
        }
    }

    /// @dev Clears every stone whose bit is set in `mask` from the board copy.
    function _removeMasked(uint256[3] memory b, uint256[2] memory mask) private pure {
        for (uint256 p; p < BOARD_SIZE; p++) {
            if ((mask[p >> 8] >> (p & 255)) & 1 == 1) {
                _set(b, p, EMPTY);
            }
        }
    }

    // ---------------------------------------------------------------------
    // Internal helpers
    // ---------------------------------------------------------------------

    /**
     * @dev The empty board, or the traditional placement of `stones` handicap
     *      stones, as seen by Black with row 0 at the top: upper right, lower
     *      left, lower right, upper left, then the sides (left and right, top
     *      and bottom). The last of 5, 7 or 9 stones goes to the center.
     */
    function _startingBoard(uint256 stones) private pure returns (uint256[3] memory b) {
        uint256[2][8] memory points = [
            [uint256(15), 3],
            [uint256(3), 15],
            [uint256(15), 15],
            [uint256(3), 3],
            [uint256(3), 9],
            [uint256(15), 9],
            [uint256(9), 3],
            [uint256(9), 15]
        ];

        if (stones >= 5 && stones % 2 == 1) {
            _set(b, 9 * WIDTH + 9, BLACK);
            stones--;
        }
        for (uint256 i; i < stones; i++) {
            _set(b, points[i][1] * WIDTH + points[i][0], BLACK);
        }
    }

    /// @dev Puts `player` on move and starts their clock.
    function _startTurn(address player) private {
        uint256 deadline = block.timestamp + moveTimeLimit;
        turn = player;
        turnDeadline = uint40(deadline);
        _clearOffers();
        emit TurnStarted(player, deadline);
    }

    /// @dev Records the caller's offer.
    function _setOffer(Offer kind) private {
        if (msg.sender == black) blackOffer = kind;
        else whiteOffer = kind;
    }

    /// @dev Both offers lapse whenever play moves on or the game ends.
    function _clearOffers() private {
        blackOffer = Offer.None;
        whiteOffer = Offer.None;
    }

    /// @dev Reverts if the game is finished or the caller is not a player.
    function _requirePlayerInGame() private view {
        if (phase == Phase.Finished) revert GameNotActive();
        if (msg.sender != black && msg.sender != white) revert NotAPlayer();
    }

    /// @dev Reverts unless play is active and the caller is on move.
    function _requireOnMove() private view {
        if (phase != Phase.Playing) revert GameNotActive();
        if (msg.sender != black && msg.sender != white) revert NotAPlayer();
        if (msg.sender != turn) revert NotYourTurn();
    }

    /// @dev Up to four orthogonal neighbors of `pos`, packed in 16-bit lanes
    ///      to avoid allocating memory. Each lane holds a position plus one,
    ///      so a zero word means there are no neighbors left to read.
    function _neighbors(uint256 pos) private pure returns (uint256 packed) {
        unchecked {
            uint256 x = pos % WIDTH;
            if (x > 0) packed = pos;
            if (x + 1 < WIDTH) packed = (packed << 16) | (pos + 2);
            if (pos >= WIDTH) packed = (packed << 16) | (pos + 1 - WIDTH);
            if (pos + WIDTH < BOARD_SIZE) packed = (packed << 16) | (pos + 1 + WIDTH);
        }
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

    /// @dev Canonical hash of a whole-board position (for superko tracking).
    function _hashBoard(uint256[3] memory b) private pure returns (bytes32) {
        return keccak256(abi.encodePacked(b[0], b[1], b[2]));
    }
}
