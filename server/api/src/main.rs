mod actions;
mod auth;
mod error;
mod games;

use std::{
    env, io,
    net::SocketAddr,
    process::ExitCode,
    str::FromStr,
    sync::Arc,
    time::{SystemTime, UNIX_EPOCH},
};

use alloy::{
    primitives::{Address, ChainId},
    signers::local::PrivateKeySigner,
    transports::http::reqwest::Url,
};
use axum::{
    Json, Router,
    extract::{FromRef, State},
    http::StatusCode,
    routing::{get, post},
};
use relayer::{Chain, ChainError};
use serde::Serialize;
use tokio::net::TcpListener;

use crate::{
    auth::{Accounts, Token},
    error::ApiError,
};

/// Names the variable but never its value, which can be a secret.
#[derive(Debug, thiserror::Error)]
enum StartupError {
    #[error("{0} is missing")]
    Missing(&'static str),
    #[error("{0} is invalid")]
    Invalid(&'static str),
    #[error("{0} must have at least 32 characters, without spaces")]
    InvalidToken(&'static str),
    #[error("PLAYER_KEY and CLAUDE_KEY must be different")]
    SameKey,
    #[error("PLAYER_TOKEN and CLAUDE_TOKEN must be different")]
    SameToken,
    #[error(transparent)]
    Chain(#[from] ChainError),
    #[error("cannot serve: {0}")]
    Serve(#[from] io::Error),
}

struct Config {
    rpc_url: Url,
    chain_id: ChainId,
    factory: Address,
    listen: SocketAddr,
    signers: [PrivateKeySigner; 2],
    accounts: Accounts,
}

impl Config {
    fn from_env() -> Result<Self, StartupError> {
        let signers: [PrivateKeySigner; 2] = [required("PLAYER_KEY")?, required("CLAUDE_KEY")?];
        let [player, claude] = [signers[0].address(), signers[1].address()];
        if player == claude {
            return Err(StartupError::SameKey);
        }
        let [player_token, claude_token] = [token("PLAYER_TOKEN")?, token("CLAUDE_TOKEN")?];
        if player_token.is_same(&claude_token) {
            return Err(StartupError::SameToken);
        }

        Ok(Self {
            rpc_url: required("RPC_URL")?,
            chain_id: required("CHAIN_ID")?,
            factory: required("FACTORY_ADDRESS")?,
            listen: optional("LISTEN")?.unwrap_or_else(|| SocketAddr::from(([127, 0, 0, 1], 3000))),
            signers,
            accounts: Accounts(Arc::new([(player_token, player), (claude_token, claude)])),
        })
    }
}

fn optional<T: FromStr>(name: &'static str) -> Result<Option<T>, StartupError> {
    match env::var(name) {
        Ok(value) if !value.is_empty() => value
            .parse()
            .map(Some)
            .map_err(|_| StartupError::Invalid(name)),
        Err(env::VarError::NotUnicode(_)) => Err(StartupError::Invalid(name)),
        _ => Ok(None),
    }
}

fn required<T: FromStr>(name: &'static str) -> Result<T, StartupError> {
    optional(name)?.ok_or(StartupError::Missing(name))
}

fn token(name: &'static str) -> Result<Token, StartupError> {
    required(name).map_err(|error| match error {
        StartupError::Invalid(name) => StartupError::InvalidToken(name),
        other => other,
    })
}

#[derive(Clone, FromRef)]
struct AppState {
    chain: Chain,
    accounts: Accounts,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Health {
    chain_id: ChainId,
    latest_block: u64,
    /// Seconds
    latest_block_age: u64,
}

async fn health(State(chain): State<Chain>) -> Result<Json<Health>, ApiError> {
    let block = chain
        .latest_block()
        .await
        .map_err(|_| ApiError::node_unavailable())?;
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |elapsed| elapsed.as_secs());

    Ok(Json(Health {
        chain_id: chain.id(),
        latest_block: block.number,
        latest_block_age: now.saturating_sub(block.timestamp),
    }))
}

/// Placeholder: reads no body and sends nothing.
async fn act() -> ApiError {
    ApiError::new(
        StatusCode::NOT_IMPLEMENTED,
        "NotImplemented",
        "Game actions are not implemented yet",
    )
}

fn router(state: AppState) -> Router {
    let v1 = Router::new()
        .route("/health", get(health))
        .route("/me", get(auth::me))
        .route("/games", get(games::list).post(actions::open))
        .route("/games/{id}", get(games::get))
        .route("/games/{id}/scoring", get(games::scoring))
        .route("/games/{id}/join", post(actions::join))
        .route("/games/{id}/actions", post(act));

    Router::new().nest("/v1", v1).with_state(state)
}

async fn run() -> Result<(), StartupError> {
    let config = Config::from_env()?;
    let chain = Chain::connect(
        config.rpc_url,
        config.chain_id,
        config.factory,
        config.signers,
    )
    .await?;
    let state = AppState {
        chain,
        accounts: config.accounts,
    };
    let listener = TcpListener::bind(config.listen).await?;

    println!("listening on http://{}", listener.local_addr()?);
    axum::serve(listener, router(state)).await?;
    Ok(())
}

#[tokio::main]
async fn main() -> ExitCode {
    match run().await {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("error: {error}");
            ExitCode::FAILURE
        }
    }
}
