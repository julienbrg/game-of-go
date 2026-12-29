use axum::{
    Json,
    extract::{Path, Query, State, rejection::QueryRejection},
    http::StatusCode,
};
use relayer::{
    Chain,
    games::{Game, GameList, ReadError, Scoring},
};
use serde::Deserialize;

use crate::error::ApiError;

const DEFAULT_LIMIT: u64 = 50;
const MAX_LIMIT: u64 = 100;

#[derive(Deserialize)]
pub struct Page {
    #[serde(default)]
    offset: u64,
    #[serde(default = "default_limit")]
    limit: u64,
}

fn default_limit() -> u64 {
    DEFAULT_LIMIT
}

pub fn read_error(error: ReadError) -> ApiError {
    match error {
        ReadError::NoSuchGame => {
            ApiError::new(StatusCode::NOT_FOUND, "NoSuchGame", "There is no such game")
        }
        ReadError::GameNotStarted => ApiError::new(
            StatusCode::CONFLICT,
            "GameNotStarted",
            "The game has not started",
        ),
        ReadError::NotInScoringPhase => ApiError::new(
            StatusCode::CONFLICT,
            "NotInScoringPhase",
            "The game is not in its scoring phase",
        ),
        ReadError::Chain(_) => ApiError::node_unavailable(),
    }
}

pub async fn list(
    State(chain): State<Chain>,
    page: Result<Query<Page>, QueryRejection>,
) -> Result<Json<GameList>, ApiError> {
    let page = page
        .ok()
        .filter(|page| (1..=MAX_LIMIT).contains(&page.limit));
    let Some(Query(page)) = page else {
        return Err(ApiError::new(
            StatusCode::BAD_REQUEST,
            "InvalidQuery",
            "offset must be a number, and limit a number from 1 to 100",
        ));
    };

    chain
        .games(page.offset, page.limit)
        .await
        .map(Json)
        .map_err(read_error)
}

pub async fn get(
    State(chain): State<Chain>,
    Path(id): Path<String>,
) -> Result<Json<Game>, ApiError> {
    let game = id.parse().map_err(read_error)?;
    chain.game(game).await.map(Json).map_err(read_error)
}

pub async fn scoring(
    State(chain): State<Chain>,
    Path(id): Path<String>,
) -> Result<Json<Scoring>, ApiError> {
    let game = id.parse().map_err(read_error)?;
    chain.scoring(game).await.map(Json).map_err(read_error)
}
