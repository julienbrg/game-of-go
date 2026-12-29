//! Transactions sent for the server's accounts.

use std::{future::Future, time::Duration};

use alloy::{
    contract::{CallBuilder, CallDecoder, Error as CallError},
    eips::BlockId,
    primitives::{Address, B256, U256},
    providers::Provider,
    rpc::types::TransactionReceipt,
    sol_types::Revert,
    transports::RpcError,
};
use serde::{Deserialize, Serialize};

use crate::{
    Chain, ChainError, NODE_TIMEOUT,
    contracts::{
        go::Go::GoErrors,
        go_factory::{
            Go::Options,
            GoFactory::{GameOpened, GameStarted, GoFactoryErrors},
        },
    },
    games::{Color, GameRef, ReadError, read},
};

const RECEIPT_TIMEOUT: Duration = Duration::from_secs(15);

#[derive(Debug, thiserror::Error, PartialEq, Eq)]
pub enum ActionError {
    #[error(transparent)]
    Read(#[from] ReadError),
    /// With the name of the contract's error
    #[error("the contract refused with {0}")]
    Refused(&'static str),
    #[error("invalid options: {0}")]
    InvalidOptions(String),
    #[error("the game has changed since move {seen}: it is at move {actual}")]
    StaleMoveCount { seen: u64, actual: u64 },
    #[error("the transaction was mined but reverted")]
    Reverted,
    #[error("the node refused the transaction")]
    RefusedByNode,
    #[error("the transaction may have been sent, but is not confirmed")]
    Unconfirmed,
}

impl From<ChainError> for ActionError {
    fn from(error: ChainError) -> Self {
        Self::Read(error.into())
    }
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct NewGame {
    /// The color of the account that opens the game
    pub color: Color,
    /// The only account that can join. Without it, anyone can
    pub opponent: Option<Address>,
    /// Seconds
    #[serde(default = "default_move_time_limit")]
    pub move_time_limit: u64,
    /// Points
    #[serde(default = "default_komi")]
    pub komi: f64,
    #[serde(default)]
    pub handicap: u64,
}

fn default_move_time_limit() -> u64 {
    3 * 24 * 60 * 60
}

fn default_komi() -> f64 {
    7.5
}

impl NewGame {
    /// The contract checks the ranges, but can't tell what a conversion would lose.
    fn options(&self) -> Result<Options, ActionError> {
        let komi_x2 = self.komi * 2.0;
        if komi_x2.fract() != 0.0 || !(0.0..=f64::from(u32::MAX)).contains(&komi_x2) {
            return Err(ActionError::InvalidOptions(
                "komi must be a positive number of points or half-points".to_owned(),
            ));
        }
        Ok(Options {
            moveTimeLimit: U256::from(self.move_time_limit),
            komiX2: U256::from(komi_x2 as u64),
            handicap: U256::from(self.handicap),
        })
    }
}

/// The move count is the last one the client has seen. It guards the actions
/// that would mean something else once the game has moved on.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(
    tag = "type",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
pub enum Action {
    Play { x: u64, y: u64, move_count: u64 },
    Pass { move_count: u64 },
    Resign,
    AcceptScore { move_count: u64 },
    DisputeScore { move_count: u64 },
    FinalizeScore,
    ClaimTimeout,
}

impl Action {
    fn move_count(self) -> Option<u64> {
        match self {
            Self::Play { move_count, .. }
            | Self::Pass { move_count }
            | Self::AcceptScore { move_count }
            | Self::DisputeScore { move_count } => Some(move_count),
            Self::Resign | Self::FinalizeScore | Self::ClaimTimeout => None,
        }
    }
}

/// A mined transaction
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Sent {
    pub transaction: B256,
    pub block: Option<u64>,
}

impl From<&TransactionReceipt> for Sent {
    fn from(receipt: &TransactionReceipt) -> Self {
        Self {
            transaction: receipt.transaction_hash,
            block: receipt.block_number,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Opened {
    pub id: u64,
    #[serde(flatten)]
    pub sent: Sent,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Joined {
    pub id: u64,
    /// The contract of the game
    pub address: Address,
    #[serde(flatten)]
    pub sent: Sent,
}

impl Chain {
    pub async fn open_game(&self, from: Address, game: NewGame) -> Result<Opened, ActionError> {
        let options = game.options()?;
        let opponent = game.opponent.unwrap_or_default();
        let as_black = game.color == Color::Black;

        let chain = self.clone();
        to_the_end(async move {
            let _turn = chain.writes.lock().await;
            let factory = chain.factory();
            let receipt = send(factory.openGame(opponent, as_black, options).from(from)).await?;
            let opened = receipt
                .decoded_log::<GameOpened>()
                .ok_or(ActionError::Unconfirmed)?;

            Ok(Opened {
                id: opened.id.saturating_to(),
                sent: Sent::from(&receipt),
            })
        })
        .await
    }

    pub async fn join_game(&self, from: Address, game: GameRef) -> Result<Joined, ActionError> {
        let chain = self.clone();
        to_the_end(async move {
            let _turn = chain.writes.lock().await;
            let block = chain.latest_block().await?;
            let id = chain.find_game(&block, game).await?.id;
            let factory = chain.factory();
            let receipt = send(factory.joinGame(U256::from(id)).from(from)).await?;
            let started = receipt
                .decoded_log::<GameStarted>()
                .ok_or(ActionError::Unconfirmed)?;

            Ok(Joined {
                id,
                address: started.go,
                sent: Sent::from(&receipt),
            })
        })
        .await
    }

    pub async fn act(
        &self,
        from: Address,
        game: GameRef,
        action: Action,
    ) -> Result<Sent, ActionError> {
        let chain = self.clone();
        to_the_end(async move {
            let _turn = chain.writes.lock().await;
            let block = chain.latest_block().await?;
            let address = chain
                .find_game(&block, game)
                .await?
                .address
                .ok_or(ReadError::GameNotStarted)?;
            let go = chain.go(address);

            if let Some(seen) = action.move_count() {
                let actual = read(go.moveCount().block(block.hash.into()).call().into_future())
                    .await?
                    .saturating_to();
                if seen != actual {
                    return Err(ActionError::StaleMoveCount { seen, actual });
                }
            }

            let receipt = match action {
                Action::Play { x, y, .. } => {
                    send(go.play(U256::from(x), U256::from(y)).from(from)).await
                }
                Action::Pass { .. } => send(go.pass().from(from)).await,
                Action::Resign => send(go.resign().from(from)).await,
                Action::AcceptScore { .. } => send(go.acceptScore().from(from)).await,
                Action::DisputeScore { .. } => send(go.disputeScore().from(from)).await,
                Action::FinalizeScore => send(go.finalizeScore().from(from)).await,
                Action::ClaimTimeout => send(go.claimTimeout().from(from)).await,
            }?;
            Ok(Sent::from(&receipt))
        })
        .await
    }
}

/// Runs `action` to its end even if the client disconnects, so that the next
/// one never starts while a transaction is on its way.
async fn to_the_end<T: Send + 'static>(
    action: impl Future<Output = Result<T, ActionError>> + Send + 'static,
) -> Result<T, ActionError> {
    match tokio::spawn(action).await {
        Ok(result) => result,
        Err(error) => std::panic::resume_unwind(error.into_panic()),
    }
}

/// Simulates a call, then sends it and waits until it is mined.
///
/// The simulation runs on the pending block, for its time: Anvil only mines when
/// there is a transaction, so its latest block can be older than a deadline.
async fn send<P: Provider, D: CallDecoder + Unpin>(
    call: CallBuilder<P, D>,
) -> Result<TransactionReceipt, ActionError> {
    let call = call.block(BlockId::pending());
    simulate(async { call.call().await }).await?;
    let gas = simulate(async { call.estimate_gas().await }).await?;
    let call = call.gas(gas);

    let receipt = tokio::time::timeout(RECEIPT_TIMEOUT, async {
        let pending = call.send().await.map_err(|error| match &error {
            CallError::TransportError(RpcError::ErrorResp(_)) => {
                refusal(&error).unwrap_or(ActionError::RefusedByNode)
            }
            _ => ActionError::Unconfirmed,
        })?;
        pending
            .get_receipt()
            .await
            .map_err(|_| ActionError::Unconfirmed)
    })
    .await
    .map_err(|_| ActionError::Unconfirmed)??;

    if receipt.status() {
        Ok(receipt)
    } else {
        Err(ActionError::Reverted)
    }
}

async fn simulate<T>(call: impl Future<Output = Result<T, CallError>>) -> Result<T, ActionError> {
    tokio::time::timeout(NODE_TIMEOUT, call)
        .await
        .map_err(|_| ChainError::NodeUnavailable)?
        .map_err(|error| refusal(&error).unwrap_or(ChainError::NodeUnavailable.into()))
}

/// Why the contracts refused a call, if they did. They only give a text for invalid options.
fn refusal(error: &CallError) -> Option<ActionError> {
    if let Some(revert) = error.as_decoded_error::<Revert>() {
        return Some(ActionError::InvalidOptions(revert.reason));
    }
    let data = error.as_revert_data()?;
    let selector = *data.first_chunk::<4>()?;
    GoErrors::name_by_selector(selector)
        .or_else(|| GoFactoryErrors::name_by_selector(selector))
        .map(ActionError::Refused)
}
