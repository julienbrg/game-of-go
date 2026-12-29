//! Plays through the API only, on an Anvil node started by each test.

mod common;

use alloy::{
    node_bindings::{Anvil, AnvilInstance},
    providers::{ProviderBuilder, ext::AnvilApi},
    transports::http::reqwest::Client,
};
use common::{CLAUDE_TOKEN, PLAYER_TOKEN, Server, body, deploy_factory};
use serde_json::{Value, json};

const ACTIONS: &str = "/v1/games/0/actions";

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

    /// The player opens game 0 as Black, and Claude joins it.
    async fn start(&self) {
        self.ok(PLAYER_TOKEN, "/v1/games", json!({ "color": "black" }))
            .await;
        self.ok(CLAUDE_TOKEN, "/v1/games/0/join", Value::Null).await;
    }

    async fn act(&self, token: &str, action: Value) {
        self.ok(token, ACTIONS, action).await;
    }

    async fn refusal(&self, token: &str, action: Value) -> (u16, String) {
        self.error(token, ACTIONS, action).await
    }

    /// Moves the clock without mining a block, as when nobody plays.
    async fn wait(&self, seconds: u64) {
        let provider = ProviderBuilder::new().connect_http(self.node.endpoint_url());
        provider.anvil_increase_time(seconds).await.unwrap();
    }

    async fn game(&self) -> Value {
        body(self.server.get("/v1/games/0").await).await
    }
}

fn play(x: u64, y: u64, move_count: u64) -> Value {
    json!({ "type": "play", "x": x, "y": y, "moveCount": move_count })
}

/// An action that carries a move count
fn at(kind: &str, move_count: u64) -> Value {
    json!({ "type": kind, "moveCount": move_count })
}

fn stale() -> (u16, String) {
    (409, "StaleMoveCount".to_owned())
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
    for path in ["/v1/games", "/v1/games/0/join", ACTIONS] {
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

#[tokio::test]
async fn plays_a_game_through_to_its_final_score() {
    let setup = Setup::new().await;
    setup.start().await;

    // Claude's lone stone sits in the player's corner.
    let mut count = 0;
    for (x, y) in [(2, 0), (2, 1), (2, 2), (1, 2), (0, 2)] {
        setup.act(PLAYER_TOKEN, play(x, y, count)).await;
        let answer = if count == 0 {
            play(0, 0, 1)
        } else {
            at("pass", count + 1)
        };
        setup.act(CLAUDE_TOKEN, answer).await;
        count += 2;
    }
    setup.act(PLAYER_TOKEN, at("pass", count)).await;
    assert_eq!(setup.game().await["state"]["phase"], "scoring");

    let old = setup.refusal(CLAUDE_TOKEN, at("acceptScore", count)).await;
    assert_eq!(old, stale());
    let old = setup.refusal(CLAUDE_TOKEN, at("disputeScore", count)).await;
    assert_eq!(old, stale());
    let early = setup.refusal(CLAUDE_TOKEN, json!({ "type": "finalizeScore" }));
    assert_eq!(early.await, refused("ScoringWindowStillOpen"));

    count += 1;
    setup.act(CLAUDE_TOKEN, at("acceptScore", count)).await;
    setup.act(PLAYER_TOKEN, at("acceptScore", count)).await;
    let state = &setup.game().await["state"];
    assert_eq!(state["phase"], "finished");
    assert_eq!(
        state["result"],
        json!({
            "outcome": "blackWins",
            "reason": "score",
            "score": { "black": 361.0, "white": 7.5 },
        })
    );
}

#[tokio::test]
async fn returns_contract_errors_by_name() {
    let setup = Setup::new().await;
    setup
        .ok(PLAYER_TOKEN, "/v1/games", json!({ "color": "black" }))
        .await;
    assert_eq!(
        setup.refusal(PLAYER_TOKEN, play(0, 0, 0)).await,
        (409, "GameNotStarted".to_owned())
    );
    setup
        .ok(CLAUDE_TOKEN, "/v1/games/0/join", Value::Null)
        .await;

    let early = setup.refusal(CLAUDE_TOKEN, play(0, 0, 0)).await;
    assert_eq!(early, refused("NotYourTurn"));
    let outside = setup.refusal(PLAYER_TOKEN, play(19, 0, 0)).await;
    assert_eq!(outside, refused("OffBoard"));
    let early = setup.refusal(CLAUDE_TOKEN, at("acceptScore", 0)).await;
    assert_eq!(early, refused("NotInScoringPhase"));
    let early = setup.refusal(CLAUDE_TOKEN, json!({ "type": "claimTimeout" }));
    assert_eq!(early.await, refused("MoveTimeNotElapsed"));

    // A ko: Black takes at (2, 1), and White can't take back at once.
    let moves = [
        (1, 0),
        (2, 0),
        (0, 1),
        (3, 1),
        (1, 2),
        (2, 2),
        (9, 9),
        (1, 1),
        (2, 1),
    ];
    for (count, (x, y)) in (0..).zip(moves) {
        let token = [PLAYER_TOKEN, CLAUDE_TOKEN][count as usize % 2];
        setup.act(token, play(x, y, count)).await;
    }
    let ko = setup.refusal(CLAUDE_TOKEN, play(1, 1, 9)).await;
    assert_eq!(ko, refused("KoViolation"));
    let occupied = setup.refusal(CLAUDE_TOKEN, play(9, 9, 9)).await;
    assert_eq!(occupied, refused("Occupied"));
    let suicide = setup.refusal(CLAUDE_TOKEN, play(0, 0, 9)).await;
    assert_eq!(suicide, refused("SuicideForbidden"));
}

#[tokio::test]
async fn plays_a_move_sent_twice_only_once() {
    let setup = Setup::new().await;
    setup.start().await;

    let pass = at("pass", 0);
    let (first, second) = tokio::join!(
        setup.server.post(PLAYER_TOKEN, ACTIONS, &pass),
        setup.server.post(PLAYER_TOKEN, ACTIONS, &pass),
    );
    let mut statuses = [first.0, second.0];
    statuses.sort_unstable();
    assert_eq!(statuses, [200, 409]);
    assert_eq!(setup.game().await["state"]["moveCount"], 1);
}

#[tokio::test]
async fn disputes_a_score_and_resigns() {
    let setup = Setup::new().await;
    setup.start().await;
    setup.act(PLAYER_TOKEN, at("pass", 0)).await;
    setup.act(CLAUDE_TOKEN, at("pass", 1)).await;

    setup.act(PLAYER_TOKEN, at("disputeScore", 2)).await;
    let state = &setup.game().await["state"];
    assert_eq!(state["phase"], "playing");
    assert_eq!(state["turn"], "black");
    assert_eq!(state["disputed"], true);

    setup.act(CLAUDE_TOKEN, json!({ "type": "resign" })).await;
    let result = &setup.game().await["state"]["result"];
    assert_eq!(result["outcome"], "blackWins");
    assert_eq!(result["reason"], "resignation");
    let late = setup.refusal(PLAYER_TOKEN, json!({ "type": "resign" }));
    assert_eq!(late.await, refused("GameNotActive"));
}

#[tokio::test]
async fn ends_a_game_once_the_time_is_over() {
    let setup = Setup::new().await;
    setup.start().await;
    setup.wait(3 * 24 * 60 * 60 + 1).await;
    setup
        .act(CLAUDE_TOKEN, json!({ "type": "claimTimeout" }))
        .await;
    let result = &setup.game().await["state"]["result"];
    assert_eq!(result["outcome"], "whiteWins");
    assert_eq!(result["reason"], "timeout");

    let setup = Setup::new().await;
    setup.start().await;
    setup.act(PLAYER_TOKEN, at("pass", 0)).await;
    setup.act(CLAUDE_TOKEN, at("pass", 1)).await;
    setup.wait(24 * 60 * 60 + 1).await;
    setup
        .act(PLAYER_TOKEN, json!({ "type": "finalizeScore" }))
        .await;
    assert_eq!(
        setup.game().await["state"]["result"]["outcome"],
        "whiteWins"
    );
}

#[tokio::test]
async fn refuses_an_invalid_action() {
    let setup = Setup::new().await;
    for action in [
        json!({}),
        json!({ "type": "undo" }),
        json!({ "type": "pass" }),
        json!({ "type": "play", "x": -1, "y": 0, "moveCount": 0 }),
    ] {
        assert_eq!(
            setup.refusal(PLAYER_TOKEN, action).await,
            (400, "InvalidBody".to_owned())
        );
    }
}

#[tokio::test]
async fn keeps_playing_after_other_transactions_of_the_account() {
    let setup = Setup::new().await;
    setup.start().await;
    setup.act(PLAYER_TOKEN, at("pass", 0)).await;

    // The factory can also be used with the same key outside the server.
    deploy_factory(&setup.node).await;
    setup.act(CLAUDE_TOKEN, play(3, 3, 1)).await;
    setup.act(PLAYER_TOKEN, play(4, 4, 2)).await;
    assert_eq!(setup.game().await["state"]["moveCount"], 3);
}
