//! Reads of the games. Everything in one answer is read at the same block.

use std::{future::Future, str::FromStr};

use alloy::{
    eips::BlockId,
    primitives::{Address, I256, U256},
    providers::{DynProvider, Provider},
    rpc::types::{Filter, Log},
    sol_types::SolEvent,
};
use serde::{Deserialize, Serialize};

use crate::{
    Chain, ChainError, LatestBlock, NODE_TIMEOUT,
    contracts::{
        go::Go::{self, GoInstance, Move, Pass},
        go_factory::GoFactory::{self, Game as FactoryGame, GoFactoryErrors, GoFactoryInstance},
    },
    request,
};

const WIDTH: usize = 19;
/// Games read per call when looking for the one at an address
const SEARCH_PAGE: u64 = 200;

#[derive(Debug, thiserror::Error, PartialEq, Eq)]
pub enum ReadError {
    #[error("there is no such game")]
    NoSuchGame,
    #[error("the game has not started")]
    GameNotStarted,
    #[error("the game is not in its scoring phase")]
    NotInScoringPhase,
    #[error(transparent)]
    Chain(#[from] ChainError),
}

/// How a client names a game: by its number in the factory, or by the address
/// of its contract once it has started.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GameRef {
    Id(u64),
    Address(Address),
}

impl FromStr for GameRef {
    type Err = ReadError;

    fn from_str(value: &str) -> Result<Self, Self::Err> {
        if value.starts_with("0x") {
            value.parse().map(Self::Address).ok()
        } else {
            value.parse().map(Self::Id).ok()
        }
        .ok_or(ReadError::NoSuchGame)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum GameStatus {
    Open,
    Started,
    Withdrawn,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum Color {
    Black,
    White,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum GamePhase {
    Playing,
    Scoring,
    Finished,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum Outcome {
    BlackWins,
    WhiteWins,
    Draw,
    Canceled,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum Reason {
    Score,
    Resignation,
    Timeout,
    Agreement,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct GameOptions {
    /// Seconds
    pub move_time_limit: u32,
    /// Points
    pub komi: f64,
    pub handicap: u8,
}

/// A game as the factory lists it. A color is `None` until its player is known.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct GameSummary {
    pub id: u64,
    pub status: GameStatus,
    /// Its contract, once it has started
    pub address: Option<Address>,
    pub opener: Address,
    pub black: Option<Address>,
    pub white: Option<Address>,
    pub options: GameOptions,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct GameList {
    /// Number of games ever opened
    pub total: u64,
    /// Newest first
    pub games: Vec<GameSummary>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Game {
    #[serde(flatten)]
    pub summary: GameSummary,
    /// Block everything was read at
    pub block: u64,
    /// `None` until the game starts
    pub state: Option<GameState>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct GameState {
    /// One string per row, from `y = 0`, with `.`, `B` or `W` for each `x`
    pub board: Vec<String>,
    pub phase: GamePhase,
    /// Player to move, while the phase is `Playing`
    pub turn: Option<Color>,
    /// Unix seconds, while the phase is `Playing`
    pub turn_deadline: Option<u64>,
    /// Plays and passes
    pub move_count: u64,
    pub captures: Captures,
    pub last_move: Option<LastMove>,
    /// Whether the only dispute allowed has been used
    pub disputed: bool,
    pub result: Option<FinalResult>,
}

/// Stones each player has captured
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Captures {
    pub black: u64,
    pub white: u64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum LastMove {
    Play { color: Color, x: u64, y: u64 },
    Pass { color: Color },
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct FinalResult {
    pub outcome: Outcome,
    pub reason: Reason,
    /// Only when the reason is `Score`
    pub score: Option<Score>,
}

/// Points, komi included for White
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Score {
    pub black: f64,
    pub white: f64,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Scoring {
    /// Block everything was read at
    pub block: u64,
    pub move_count: u64,
    pub score: Score,
    pub dead: Vec<Point>,
    pub accepted: Accepted,
    /// Unix seconds. Anyone can finalize the score after it
    pub deadline: u64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Point {
    pub x: usize,
    pub y: usize,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Accepted {
    pub black: bool,
    pub white: bool,
}

impl Chain {
    /// Up to `limit` games, newest first, skipping the first `offset`.
    pub async fn games(&self, offset: u64, limit: u64) -> Result<GameList, ReadError> {
        let block = self.latest_block().await?;
        let total = self.game_count(&block).await?;

        let end = total.saturating_sub(offset);
        let start = end.saturating_sub(limit);
        let mut games = self.games_between(&block, start, end).await?;
        games.reverse();

        Ok(GameList { total, games })
    }

    pub async fn game(&self, game: GameRef) -> Result<Game, ReadError> {
        let block = self.latest_block().await?;
        let summary = self.find_game(&block, game).await?;
        let state = match summary.address {
            Some(address) => Some(self.game_state(&block, address, &summary).await?),
            None => None,
        };

        Ok(Game {
            summary,
            block: block.number,
            state,
        })
    }

    pub async fn scoring(&self, game: GameRef) -> Result<Scoring, ReadError> {
        let block = self.latest_block().await?;
        let address = self
            .find_game(&block, game)
            .await?
            .address
            .ok_or(ReadError::GameNotStarted)?;
        let go = self.go(address);
        let at = BlockId::from(block.hash);

        let phase = read(go.phase().block(at).call().into_future()).await?;
        if game_phase(phase)? != GamePhase::Scoring {
            return Err(ReadError::NotInScoringPhase);
        }
        let move_count = read(go.moveCount().block(at).call().into_future()).await?;
        let state = read(go.getScoringState().block(at).call().into_future()).await?;

        Ok(Scoring {
            block: block.number,
            move_count: move_count.saturating_to(),
            score: score(state.blackX2, state.whiteX2),
            dead: state
                .dead
                .iter()
                .enumerate()
                .filter(|(_, dead)| **dead)
                .map(|(position, _)| Point {
                    x: position % WIDTH,
                    y: position / WIDTH,
                })
                .collect(),
            accepted: Accepted {
                black: state.acceptedByBlack,
                white: state.acceptedByWhite,
            },
            deadline: state.deadline.saturating_to(),
        })
    }

    pub(crate) fn factory(&self) -> GoFactoryInstance<&DynProvider> {
        GoFactory::new(self.factory, &self.provider)
    }

    pub(crate) fn go(&self, address: Address) -> GoInstance<&DynProvider> {
        Go::new(address, &self.provider)
    }

    async fn game_count(&self, block: &LatestBlock) -> Result<u64, ReadError> {
        let factory = self.factory();
        let count = read(
            factory
                .gameCount()
                .block(block.hash.into())
                .call()
                .into_future(),
        )
        .await?;
        Ok(count.saturating_to())
    }

    /// Games with an id from `start` to `end`, excluded, oldest first
    async fn games_between(
        &self,
        block: &LatestBlock,
        start: u64,
        end: u64,
    ) -> Result<Vec<GameSummary>, ReadError> {
        if start >= end {
            return Ok(Vec::new());
        }
        let factory = self.factory();
        let page = read(
            factory
                .getGames(U256::from(start), U256::from(end - start))
                .block(block.hash.into())
                .call()
                .into_future(),
        )
        .await?;
        (start..)
            .zip(page)
            .map(|(id, game)| summary(id, game))
            .collect()
    }

    /// An address is only looked for in the factory's list, so that the
    /// contract of someone else is never read as a game.
    pub(crate) async fn find_game(
        &self,
        block: &LatestBlock,
        game: GameRef,
    ) -> Result<GameSummary, ReadError> {
        match game {
            GameRef::Id(id) => {
                let factory = self.factory();
                let game = read(
                    factory
                        .getGame(U256::from(id))
                        .block(block.hash.into())
                        .call()
                        .into_future(),
                )
                .await?;
                summary(id, game)
            }
            GameRef::Address(address) => {
                let mut end = self.game_count(block).await?;
                while end > 0 {
                    let start = end.saturating_sub(SEARCH_PAGE);
                    let page = self.games_between(block, start, end).await?;
                    if let Some(found) = page.into_iter().find(|game| game.address == Some(address))
                    {
                        return Ok(found);
                    }
                    end = start;
                }
                Err(ReadError::NoSuchGame)
            }
        }
    }

    async fn game_state(
        &self,
        block: &LatestBlock,
        address: Address,
        summary: &GameSummary,
    ) -> Result<GameState, ReadError> {
        let go = self.go(address);
        let at = BlockId::from(block.hash);
        let state = read(go.getGameState().block(at).call().into_future()).await?;

        let phase = game_phase(state.currentPhase)?;
        let playing = phase == GamePhase::Playing;
        let color = |player: Address| {
            if summary.black == Some(player) {
                Color::Black
            } else {
                Color::White
            }
        };

        let result = match (outcome(state.finalResult)?, reason(state.reason)?) {
            (Some(outcome), Some(reason)) => Some(FinalResult {
                outcome,
                reason,
                score: if reason == Reason::Score {
                    let black = read(go.blackScoreX2().block(at).call().into_future()).await?;
                    let white = read(go.whiteScoreX2().block(at).call().into_future()).await?;
                    Some(score(black, white))
                } else {
                    None
                },
            }),
            _ => None,
        };
        let last_move = if state.moves.is_zero() {
            None
        } else {
            self.last_move(block, address, state.moves, color).await
        };

        Ok(GameState {
            board: state
                .cells
                .chunks(WIDTH)
                .map(|row| {
                    row.iter()
                        .map(|cell| match cell {
                            1 => 'B',
                            2 => 'W',
                            _ => '.',
                        })
                        .collect()
                })
                .collect(),
            phase,
            turn: playing.then(|| color(state.currentTurn)),
            turn_deadline: playing.then(|| state.turnDeadline.saturating_to()),
            move_count: state.moves.saturating_to(),
            captures: Captures {
                black: state.whiteStonesCaptured.saturating_to(),
                white: state.blackStonesCaptured.saturating_to(),
            },
            last_move,
            disputed: state.wasDisputed,
            result,
        })
    }

    /// The contract doesn't store its last move, so it comes from its events.
    /// `None` if the node doesn't return them: the board is still worth reading.
    async fn last_move(
        &self,
        block: &LatestBlock,
        address: Address,
        move_count: U256,
        color: impl Fn(Address) -> Color,
    ) -> Option<LastMove> {
        let filter = Filter::new()
            .address(address)
            .event_signature(vec![Move::SIGNATURE_HASH, Pass::SIGNATURE_HASH])
            .from_block(0)
            .to_block(block.number);
        let logs = request(async { self.provider.get_logs(&filter).await })
            .await
            .ok()?;

        logs.iter()
            .rev()
            .find_map(|log| decode_move(log, move_count, &color))
    }
}

fn decode_move(log: &Log, move_count: U256, color: impl Fn(Address) -> Color) -> Option<LastMove> {
    if let Ok(event) = log.log_decode::<Move>() {
        let event = event.inner.data;
        return (event.moveNumber == move_count).then(|| LastMove::Play {
            color: color(event.player),
            x: event.x.saturating_to(),
            y: event.y.saturating_to(),
        });
    }
    let event = log.log_decode::<Pass>().ok()?.inner.data;
    (event.moveNumber == move_count).then(|| LastMove::Pass {
        color: color(event.player),
    })
}

// The bindings give the contracts' enums as numbers, in the order of their declaration.

fn summary(id: u64, game: FactoryGame) -> Result<GameSummary, ReadError> {
    let status = match game.status {
        0 => GameStatus::Open,
        1 => GameStatus::Started,
        2 => GameStatus::Withdrawn,
        _ => return Err(ChainError::NodeUnavailable.into()),
    };
    let opponent = known(game.opponent);
    let (black, white) = if game.openerIsBlack {
        (Some(game.opener), opponent)
    } else {
        (opponent, Some(game.opener))
    };

    Ok(GameSummary {
        id,
        status,
        address: known(game.go),
        opener: game.opener,
        black,
        white,
        options: GameOptions {
            move_time_limit: game.moveTimeLimit,
            komi: f64::from(game.komiX2) / 2.0,
            handicap: game.handicap,
        },
    })
}

fn known(address: Address) -> Option<Address> {
    (!address.is_zero()).then_some(address)
}

fn game_phase(phase: u8) -> Result<GamePhase, ReadError> {
    match phase {
        0 => Ok(GamePhase::Playing),
        1 => Ok(GamePhase::Scoring),
        2 => Ok(GamePhase::Finished),
        _ => Err(ChainError::NodeUnavailable.into()),
    }
}

fn outcome(result: u8) -> Result<Option<Outcome>, ReadError> {
    match result {
        0 => Ok(None),
        1 => Ok(Some(Outcome::BlackWins)),
        2 => Ok(Some(Outcome::WhiteWins)),
        3 => Ok(Some(Outcome::Draw)),
        4 => Ok(Some(Outcome::Canceled)),
        _ => Err(ChainError::NodeUnavailable.into()),
    }
}

fn reason(reason: u8) -> Result<Option<Reason>, ReadError> {
    match reason {
        0 => Ok(None),
        1 => Ok(Some(Reason::Score)),
        2 => Ok(Some(Reason::Resignation)),
        3 => Ok(Some(Reason::Timeout)),
        4 => Ok(Some(Reason::Agreement)),
        _ => Err(ChainError::NodeUnavailable.into()),
    }
}

/// The contracts count in half-points.
fn score(black_x2: I256, white_x2: I256) -> Score {
    let points = |x2: I256| x2.as_i64() as f64 / 2.0;
    Score {
        black: points(black_x2),
        white: points(white_x2),
    }
}

pub(crate) async fn read<T>(
    call: impl Future<Output = Result<T, alloy::contract::Error>>,
) -> Result<T, ReadError> {
    tokio::time::timeout(NODE_TIMEOUT, call)
        .await
        .map_err(|_| ChainError::NodeUnavailable)?
        .map_err(
            |error| match error.as_decoded_interface_error::<GoFactoryErrors>() {
                Some(GoFactoryErrors::NoSuchGame(_)) => ReadError::NoSuchGame,
                _ => ChainError::NodeUnavailable.into(),
            },
        )
}
