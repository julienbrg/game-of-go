//! The accounts of the server and their tokens.

mod common;

use alloy::{node_bindings::Anvil, primitives::Address, transports::http::reqwest::Client};
use common::{
    CLAUDE_KEY, CLAUDE_TOKEN, PLAYER_KEY, PLAYER_TOKEN, Server, body, command, deploy_factory,
};
use serde_json::{Value, json};

async fn me(server: &Server, authorization: Option<&str>) -> (u16, Value) {
    let mut request = Client::new().get(format!("{}/v1/me", server.url));
    if let Some(value) = authorization {
        request = request.header("authorization", value);
    }
    let response = request.send().await.unwrap();
    (response.status().as_u16(), body(response).await)
}

#[tokio::test]
async fn a_token_gives_its_account_and_the_other_one() {
    let node = Anvil::new().spawn();
    let server = Server::start(&node, deploy_factory(&node).await);
    let [player, claude] =
        [0, 1].map(|index| serde_json::to_value(node.addresses()[index]).unwrap());

    assert_eq!(
        me(&server, Some(&format!("Bearer {PLAYER_TOKEN}"))).await,
        (200, json!({ "address": player, "opponent": claude }))
    );
    assert_eq!(
        me(&server, Some(&format!("bearer {CLAUDE_TOKEN}"))).await,
        (200, json!({ "address": claude, "opponent": player }))
    );
}

#[tokio::test]
async fn refuses_a_missing_or_wrong_token() {
    let node = Anvil::new().spawn();
    let server = Server::start(&node, deploy_factory(&node).await);

    let wrong = [
        None,
        Some(String::new()),
        Some("Bearer ".to_owned()),
        Some(PLAYER_TOKEN.to_owned()),
        Some(format!("Basic {PLAYER_TOKEN}")),
        Some(format!("Bearer {PLAYER_TOKEN}x")),
        Some(format!("Bearer {}", &PLAYER_TOKEN[1..])),
    ];
    for authorization in wrong {
        let (status, body) = me(&server, authorization.as_deref()).await;
        assert_eq!(status, 401, "{authorization:?}");
        assert_eq!(body["error"]["code"], "Unauthorized");
    }
}

/// Expects the server to stop at startup with `name` set to `value`, without printing a secret.
fn refuses(name: &str, value: &str, reason: &str) {
    let output = command("http://127.0.0.1:1", 31337, Address::ZERO)
        .env(name, value)
        .output()
        .unwrap();
    assert!(!output.status.success());
    let printed = String::from_utf8([output.stdout, output.stderr].concat()).unwrap();
    assert!(
        printed.contains(name) && printed.contains(reason),
        "{printed}"
    );
    for secret in [PLAYER_KEY, CLAUDE_KEY, PLAYER_TOKEN, CLAUDE_TOKEN, value] {
        assert!(secret.is_empty() || !printed.contains(secret), "{printed}");
    }
}

#[test]
fn refuses_unusable_accounts() {
    for name in ["PLAYER_KEY", "CLAUDE_KEY", "PLAYER_TOKEN", "CLAUDE_TOKEN"] {
        refuses(name, "", "missing");
    }
    refuses("PLAYER_KEY", "0x1234", "invalid");
    refuses("CLAUDE_KEY", PLAYER_KEY, "must be different");
    refuses("PLAYER_TOKEN", "too-short", "at least 32 characters");
    refuses(
        "PLAYER_TOKEN",
        &"with spaces ".repeat(4),
        "at least 32 characters",
    );
    refuses("CLAUDE_TOKEN", PLAYER_TOKEN, "must be different");
}
