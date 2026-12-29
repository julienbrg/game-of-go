//! Starts the server binary against a test's Anvil node.

// Each test file compiles this module, and none uses all of it.
#![allow(dead_code)]

use std::{
    io::{BufRead, BufReader},
    process::{Child, Command, Stdio},
};

use alloy::{
    network::EthereumWallet,
    node_bindings::AnvilInstance,
    primitives::Address,
    providers::ProviderBuilder,
    signers::local::PrivateKeySigner,
    transports::http::reqwest::{Client, Response},
};
use relayer::contracts::go_factory::GoFactory;
use serde_json::Value;

/// Anvil's first two accounts
pub const PLAYER_KEY: &str = "0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80";
pub const CLAUDE_KEY: &str = "0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d";
pub const PLAYER_TOKEN: &str = "player-token-player-token-player-token";
pub const CLAUDE_TOKEN: &str = "claude-token-claude-token-claude-token";

pub struct Server {
    process: Child,
    pub url: String,
}

impl Server {
    pub fn start(node: &AnvilInstance, factory: Address) -> Self {
        let mut process = command(&node.endpoint(), node.chain_id(), factory)
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        let mut line = String::new();
        BufReader::new(process.stdout.take().unwrap())
            .read_line(&mut line)
            .unwrap();
        let url = line
            .trim()
            .strip_prefix("listening on ")
            .expect("the server should start")
            .to_owned();

        Self { process, url }
    }

    pub async fn get(&self, path: &str) -> Response {
        let url = format!("{}{path}", self.url);
        Client::new().get(url).send().await.unwrap()
    }

    pub async fn post(&self, token: &str, path: &str, json: &Value) -> (u16, Value) {
        let response = Client::new()
            .post(format!("{}{path}", self.url))
            .header("authorization", format!("Bearer {token}"))
            .header("content-type", "application/json")
            .body(json.to_string())
            .send()
            .await
            .unwrap();
        (response.status().as_u16(), body(response).await)
    }
}

impl Drop for Server {
    fn drop(&mut self) {
        let _ = self.process.kill();
        let _ = self.process.wait();
    }
}

pub fn command(rpc_url: &str, chain_id: u64, factory: Address) -> Command {
    let mut command = Command::new(env!("CARGO_BIN_EXE_api"));
    command
        .env("RPC_URL", rpc_url)
        .env("CHAIN_ID", chain_id.to_string())
        .env("FACTORY_ADDRESS", factory.to_string())
        .env("LISTEN", "127.0.0.1:0")
        .env("PLAYER_KEY", PLAYER_KEY)
        .env("CLAUDE_KEY", CLAUDE_KEY)
        .env("PLAYER_TOKEN", PLAYER_TOKEN)
        .env("CLAUDE_TOKEN", CLAUDE_TOKEN);
    command
}

pub async fn deploy_factory(node: &AnvilInstance) -> Address {
    let signer: PrivateKeySigner = node.keys()[0].clone().into();
    let provider = ProviderBuilder::new()
        .wallet(EthereumWallet::from(signer))
        .connect_http(node.endpoint_url());
    *GoFactory::deploy(provider).await.unwrap().address()
}

pub async fn body(response: Response) -> Value {
    serde_json::from_str(&response.text().await.unwrap()).unwrap()
}
