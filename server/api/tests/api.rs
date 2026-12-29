//! Runs the server binary against an Anvil node started by each test.

mod common;

use alloy::{node_bindings::Anvil, primitives::Address, transports::http::reqwest::Client};
use common::{Server, body, command, deploy_factory};
use serde_json::json;

/// Expects the server to stop at startup, and returns what it printed.
fn startup_error(rpc_url: &str, chain_id: u64, factory: Address) -> String {
    let output = command(rpc_url, chain_id, factory).output().unwrap();
    assert!(!output.status.success());
    String::from_utf8(output.stderr).unwrap()
}

#[tokio::test]
async fn health_reports_the_latest_block() {
    let node = Anvil::new().spawn();
    let server = Server::start(&node, deploy_factory(&node).await);

    let response = server.get("/v1/health").await;

    assert_eq!(response.status(), 200);
    let health = body(response).await;
    assert_eq!(health["chainId"], 31337);
    assert_eq!(health["latestBlock"], 1);
    assert!(health["latestBlockAge"].as_u64().unwrap() < 60);
}

#[tokio::test]
async fn health_fails_when_the_node_is_down() {
    let node = Anvil::new().spawn();
    let server = Server::start(&node, deploy_factory(&node).await);
    drop(node);

    let response = server.get("/v1/health").await;

    assert_eq!(response.status(), 503);
    assert_eq!(body(response).await["error"]["code"], "NodeUnavailable");
}

#[tokio::test]
async fn actions_are_not_implemented() {
    let node = Anvil::new().spawn();
    let server = Server::start(&node, deploy_factory(&node).await);

    let action = json!({ "type": "play", "x": 3, "y": 3, "moveCount": 0 });
    let response = Client::new()
        .post(format!("{}/v1/games/0/actions", server.url))
        .header("content-type", "application/json")
        .body(action.to_string())
        .send()
        .await
        .unwrap();

    assert_eq!(response.status(), 501);
    assert_eq!(body(response).await["error"]["code"], "NotImplemented");
}

#[test]
fn refuses_mainnet() {
    let node = Anvil::new().chain_id(1).spawn();
    let error = startup_error(&node.endpoint(), 1, Address::ZERO);
    assert!(error.contains("mainnet"), "{error}");
}

#[test]
fn refuses_another_chain() {
    let node = Anvil::new().spawn();
    let error = startup_error(&node.endpoint(), 11155111, Address::ZERO);
    assert!(error.contains("chain 31337, not 11155111"), "{error}");
}

#[test]
fn refuses_an_address_without_code() {
    let node = Anvil::new().spawn();
    let error = startup_error(&node.endpoint(), 31337, Address::repeat_byte(0x11));
    assert!(error.contains("no contract"), "{error}");
}

#[test]
fn does_not_print_the_node_url() {
    let error = startup_error("http://127.0.0.1:1/secret", 31337, Address::ZERO);
    assert!(error.contains("unreachable"), "{error}");
    assert!(!error.contains("secret"), "{error}");
}
