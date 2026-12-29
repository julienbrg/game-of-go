//! Plays through the API only, on an Anvil node started by each test.

mod common;

use alloy::{
    node_bindings::{Anvil, AnvilInstance},
    transports::http::reqwest::Client,
};
use common::{CLAUDE_TOKEN, PLAYER_TOKEN, Server, body, deploy_factory};
use serde_json::{Value, json};

struct Setup {
    node: AnvilInstance,
    server: Server,
}

impl Setup {
    async fn new() -> Self {
        let node = Anvil::new().spawn();
        let server = Server::start(&node, deploy_factory(&node).await);
        Self { node, server }
    }

    fn address(&self, index: usize) -> Value {
        serde_json::to_value(self.node.addresses()[index]).unwrap()
    }

    async fn ok(&self, token: &str, path: &str, json: Value) -> Value {
        let (status, body) = self.server.post(token, path, &json).await;
        assert!(status == 200 || status == 201, "{status} {body}");
        body
    }

    async fn error(&self, token: &str, path: &str, json: Value) -> (u16, String) {
        let (status, body) = self.server.post(token, path, &json).await;
        (status, body["error"]["code"].as_str().unwrap().to_owned())
    }

    async fn game(&self) -> Value {
        body(self.server.get("/v1/games/0").await).await
    }
}

fn refused(name: &str) -> (u16, String) {
    (422, name.to_owned())
}

#[tokio::test]
async fn opens_and_joins_a_game() {
    let setup = Setup::new().await;

    let game = json!({ "color": "white", "opponent": setup.address(1) });
    let (status, opened) = setup.server.post(PLAYER_TOKEN, "/v1/games", &game).await;
    assert_eq!(status, 201);
    assert_eq!(opened["id"], 0);
    assert_eq!(opened["block"], 2);
    assert!(opened["transaction"].as_str().unwrap().starts_with("0x"));

    let game = setup.game().await;
    assert_eq!(game["status"], "open");
    assert_eq!(game["black"], setup.address(1));
    assert_eq!(game["white"], setup.address(0));
    assert_eq!(
        game["options"],
        json!({ "moveTimeLimit": 259_200, "komi": 7.5, "handicap": 0 })
    );

    let join = "/v1/games/0/join";
    let again = setup.error(PLAYER_TOKEN, join, Value::Null).await;
    assert_eq!(again, refused("CannotPlayYourself"));
    let joined = setup.ok(CLAUDE_TOKEN, join, Value::Null).await;
    let game = setup.game().await;
    assert_eq!(game["status"], "started");
    assert_eq!(joined["id"], 0);
    assert_eq!(joined["address"], game["address"]);

    let again = setup.error(CLAUDE_TOKEN, join, Value::Null).await;
    assert_eq!(again, refused("GameNotOpen"));
    let unknown = setup.error(CLAUDE_TOKEN, "/v1/games/7/join", Value::Null);
    assert_eq!(unknown.await, (404, "NoSuchGame".to_owned()));
}

#[tokio::test]
async fn refuses_a_game_with_invalid_options() {
    let setup = Setup::new().await;
    let open = |options: Value| setup.error(PLAYER_TOKEN, "/v1/games", options);

    for options in [
        json!({ "color": "black", "komi": 50.5 }),
        json!({ "color": "black", "komi": 0.3 }),
        json!({ "color": "black", "komi": -1 }),
        json!({ "color": "black", "handicap": 1 }),
        json!({ "color": "black", "moveTimeLimit": 1 }),
    ] {
        assert_eq!(open(options).await, refused("InvalidOptions"));
    }
    let yourself = json!({ "color": "black", "opponent": setup.address(0) });
    assert_eq!(open(yourself).await, refused("CannotPlayYourself"));
    for body in [
        json!({}),
        json!({ "color": "red" }),
        json!({ "color": "black", "opponent": "0x12" }),
        json!({ "color": "black", "handicaps": 2 }),
    ] {
        assert_eq!(open(body).await, (400, "InvalidBody".to_owned()));
    }
}

#[tokio::test]
async fn needs_a_token() {
    let setup = Setup::new().await;
    for path in ["/v1/games", "/v1/games/0/join"] {
        let url = format!("{}{path}", setup.server.url);
        let response = Client::new().post(url).send().await.unwrap();
        assert_eq!(response.status(), 401);
        assert_eq!(response.headers()["www-authenticate"], "Bearer");

        let wrong = setup
            .error("wrong", path, json!({ "color": "black" }))
            .await;
        assert_eq!(wrong, (401, "Unauthorized".to_owned()));
    }
}
