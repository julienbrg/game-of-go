mod games;

use std::{
    env, io,
    net::SocketAddr,
    process::ExitCode,
    str::FromStr,
    time::{SystemTime, UNIX_EPOCH},
};

use alloy::{
    primitives::{Address, ChainId},
    transports::http::reqwest::Url,
};
use axum::{
    Json, Router,
    extract::State,
    http::StatusCode,
    routing::{get, post},
};
use relayer::{Chain, ChainError};
use serde::Serialize;
use tokio::net::TcpListener;

/// Names the variable but never its value, which can be a secret.
#[derive(Debug, thiserror::Error)]
enum StartupError {
    #[error("{0} is missing")]
    Missing(&'static str),
    #[error("{0} is invalid")]
    Invalid(&'static str),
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
}

impl Config {
    fn from_env() -> Result<Self, StartupError> {
        Ok(Self {
            rpc_url: required("RPC_URL")?,
            chain_id: required("CHAIN_ID")?,
            factory: required("FACTORY_ADDRESS")?,
            listen: optional("LISTEN")?.unwrap_or_else(|| SocketAddr::from(([127, 0, 0, 1], 3000))),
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

#[derive(Serialize)]
struct ErrorBody {
    error: ErrorDetail,
}

#[derive(Serialize)]
struct ErrorDetail {
    code: &'static str,
    message: &'static str,
}

type ApiError = (StatusCode, Json<ErrorBody>);

fn api_error(status: StatusCode, code: &'static str, message: &'static str) -> ApiError {
    let error = ErrorDetail { code, message };
    (status, Json(ErrorBody { error }))
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Health {
    chain_id: ChainId,
    latest_block: u64,
    /// Seconds
    latest_block_age: u64,
}

fn node_unavailable() -> ApiError {
    api_error(
        StatusCode::SERVICE_UNAVAILABLE,
        "NodeUnavailable",
        "The Ethereum node is unreachable",
    )
}

async fn health(State(chain): State<Chain>) -> Result<Json<Health>, ApiError> {
    let block = chain.latest_block().await.map_err(|_| node_unavailable())?;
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
    api_error(
        StatusCode::NOT_IMPLEMENTED,
        "NotImplemented",
        "Game actions are not implemented yet",
    )
}

fn router(chain: Chain) -> Router {
    let v1 = Router::new()
        .route("/health", get(health))
        .route("/games", get(games::list))
        .route("/games/{id}", get(games::get))
        .route("/games/{id}/scoring", get(games::scoring))
        .route("/games/{id}/actions", post(act));

    Router::new().nest("/v1", v1).with_state(chain)
}

async fn run() -> Result<(), StartupError> {
    let config = Config::from_env()?;
    let chain = Chain::connect(config.rpc_url, config.chain_id, config.factory).await?;
    let listener = TcpListener::bind(config.listen).await?;

    println!("listening on http://{}", listener.local_addr()?);
    axum::serve(listener, router(chain)).await?;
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
