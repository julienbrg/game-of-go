//! The two accounts the server acts for. The token of a request says which one.

use std::{str::FromStr, sync::Arc};

use alloy::primitives::Address;
use axum::{
    Json,
    extract::{FromRef, FromRequestParts},
    http::{StatusCode, header::AUTHORIZATION, request::Parts},
};
use serde::Serialize;
use subtle::ConstantTimeEq;

use crate::error::ApiError;

const MIN_LENGTH: usize = 32;

/// Has no `Debug` or `Display`, so that it can't be printed.
pub struct Token(String);

impl FromStr for Token {
    type Err = ();

    fn from_str(value: &str) -> Result<Self, Self::Err> {
        let valid = value.len() >= MIN_LENGTH && value.bytes().all(|byte| byte.is_ascii_graphic());
        valid.then(|| Self(value.to_owned())).ok_or(())
    }
}

impl Token {
    /// Takes the same time wherever the two differ.
    pub fn matches(&self, other: &[u8]) -> bool {
        self.0.as_bytes().ct_eq(other).into()
    }

    pub fn is_same(&self, other: &Self) -> bool {
        self.matches(other.0.as_bytes())
    }
}

#[derive(Clone)]
pub struct Accounts(pub Arc<[(Token, Address); 2]>);

/// The account that a request acts for. A handler that takes it needs a token.
#[derive(Clone, Copy, Serialize)]
pub struct Account {
    pub address: Address,
    opponent: Address,
}

impl Accounts {
    fn find(&self, token: &[u8]) -> Option<Account> {
        let [(first_token, first), (second_token, second)] = &*self.0;
        let is_first = first_token.matches(token);
        let is_second = second_token.matches(token);

        let (address, opponent) = match (is_first, is_second) {
            (true, _) => (*first, *second),
            (_, true) => (*second, *first),
            _ => return None,
        };
        Some(Account { address, opponent })
    }
}

impl<S> FromRequestParts<S> for Account
where
    Accounts: FromRef<S>,
    S: Send + Sync,
{
    type Rejection = ApiError;

    async fn from_request_parts(parts: &mut Parts, state: &S) -> Result<Self, Self::Rejection> {
        parts
            .headers
            .get(AUTHORIZATION)
            .and_then(|value| value.as_bytes().split_at_checked("Bearer ".len()))
            .filter(|(scheme, _)| scheme.eq_ignore_ascii_case(b"Bearer "))
            .and_then(|(_, token)| Accounts::from_ref(state).find(token))
            .ok_or_else(|| {
                ApiError::new(
                    StatusCode::UNAUTHORIZED,
                    "Unauthorized",
                    "This needs the API token of a player",
                )
            })
    }
}

pub async fn me(account: Account) -> Json<Account> {
    Json(account)
}
