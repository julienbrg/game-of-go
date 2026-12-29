use axum::{
    Json,
    extract::{Path, State, rejection::JsonRejection},
    http::StatusCode,
};
use relayer::{
    Chain,
    actions::{Action, ActionError, Joined, NewGame, Opened, Sent},
};

use crate::{auth::Account, error::ApiError, games::read_error};

fn action_error(error: ActionError) -> ApiError {
    match error {
        ActionError::Read(error) => read_error(error),
        ActionError::Refused(name) => {
            ApiError::new(StatusCode::UNPROCESSABLE_ENTITY, name, refusal(name))
        }
        ActionError::InvalidOptions(reason) => {
            ApiError::new(StatusCode::UNPROCESSABLE_ENTITY, "InvalidOptions", reason)
        }
        ActionError::StaleMoveCount { seen, actual } => ApiError::new(
            StatusCode::CONFLICT,
            "StaleMoveCount",
            format!("The game is at move {actual}, not {seen}: read it again"),
        ),
        ActionError::Reverted => ApiError::new(
            StatusCode::CONFLICT,
            "TransactionReverted",
            "The game changed before the transaction was mined",
        ),
        ActionError::RefusedByNode => ApiError::new(
            StatusCode::BAD_GATEWAY,
            "TransactionRefused",
            "The Ethereum node refused the transaction: the account may lack ETH",
        ),
        ActionError::Unconfirmed => ApiError::new(
            StatusCode::GATEWAY_TIMEOUT,
            "TransactionUnconfirmed",
            "The transaction may have been sent: read the game before trying again",
        ),
    }
}

/// The meaning of a contract error
fn refusal(name: &str) -> &'static str {
    match name {
        "NotAPlayer" => "This account doesn't play in this game",
        "NotYourTurn" => "The other player is to move",
        "GameNotActive" => "The phase of the game doesn't allow this",
        "NotInScoringPhase" => "The game is not in its scoring phase",
        "ScoringWindowStillOpen" => "The time to dispute the score isn't over",
        "MoveTimeNotElapsed" => "The player to move still has time",
        "OffBoard" => "Coordinates go from 0 to 18",
        "Occupied" => "There is already a stone there",
        "SuicideForbidden" => "The stone would have no liberty",
        "KoViolation" => "The move would repeat an earlier position",
        "GameNotOpen" => "The game has already been joined or withdrawn",
        "ReservedForAnotherPlayer" => "The game was opened for someone else",
        "CannotPlayYourself" => "A player can't be their own opponent",
        _ => "The contract refused",
    }
}

fn valid<T>(body: Result<Json<T>, JsonRejection>) -> Result<T, ApiError> {
    body.map(|Json(body)| body).map_err(|rejection| {
        ApiError::new(
            StatusCode::BAD_REQUEST,
            "InvalidBody",
            rejection.body_text(),
        )
    })
}

pub async fn open(
    account: Account,
    State(chain): State<Chain>,
    body: Result<Json<NewGame>, JsonRejection>,
) -> Result<(StatusCode, Json<Opened>), ApiError> {
    chain
        .open_game(account.address, valid(body)?)
        .await
        .map(|opened| (StatusCode::CREATED, Json(opened)))
        .map_err(action_error)
}

pub async fn join(
    account: Account,
    State(chain): State<Chain>,
    Path(id): Path<String>,
) -> Result<Json<Joined>, ApiError> {
    let game = id.parse().map_err(read_error)?;
    chain
        .join_game(account.address, game)
        .await
        .map(Json)
        .map_err(action_error)
}

pub async fn act(
    account: Account,
    State(chain): State<Chain>,
    Path(id): Path<String>,
    body: Result<Json<Action>, JsonRejection>,
) -> Result<Json<Sent>, ApiError> {
    let game = id.parse().map_err(read_error)?;
    chain
        .act(account.address, game, valid(body)?)
        .await
        .map(Json)
        .map_err(action_error)
}
