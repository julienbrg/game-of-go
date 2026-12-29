//! Reads games played directly on the contracts, on an Anvil node started by each test.

mod common;

use alloy::{
    network::EthereumWallet,
    node_bindings::{Anvil, AnvilInstance},
    primitives::{Address, U256},
    providers::{DynProvider, Provider, ProviderBuilder},
    signers::local::PrivateKeySigner,
};
use common::{Server, body, deploy_factory};
use relayer::contracts::{
    go::Go::{self, GoInstance},
    go_factory::{Go::Options, GoFactory, GoFactory::GoFactoryInstance},
};
use serde_json::{Value, json};

/// Sends a transaction and waits for it. A macro, since each call has its own type.
macro_rules! send {
    ($call:expr) => {
        assert!(
            $call
                .send()
                .await
                .unwrap()
                .get_receipt()
                .await
                .unwrap()
                .status()
        )
    };
}

struct Setup {
    node: AnvilInstance,
    factory: Address,
    server: Server,
}

impl Setup {
    async fn new() -> Self {
        let node = Anvil::new().spawn();
        let factory = deploy_factory(&node).await;
        let server = Server::start(&node, factory);
        Self {
            node,
            factory,
            server,
        }
    }

    fn player(&self, index: usize) -> Address {
        self.node.addresses()[index]
    }

    fn provider(&self, index: usize) -> DynProvider {
        let signer: PrivateKeySigner = self.node.keys()[index].clone().into();
        ProviderBuilder::new()
            .wallet(EthereumWallet::from(signer))
            .connect_http(self.node.endpoint_url())
            .erased()
    }

    fn factory_as(&self, index: usize) -> GoFactoryInstance<DynProvider> {
        GoFactory::new(self.factory, self.provider(index))
    }

    /// Player 0 opens a game with a 7.5 komi.
    async fn open(&self, opponent: Address, as_black: bool, handicap: u64) {
        let options = Options {
            moveTimeLimit: U256::from(259_200),
            komiX2: U256::from(15),
            handicap: U256::from(handicap),
        };
        send!(self.factory_as(0).openGame(opponent, as_black, options));
    }

    /// Player 1 joins. Returns the game as player 0 and as player 1.
    async fn join(&self, id: u64) -> [GoInstance<DynProvider>; 2] {
        send!(self.factory_as(1).joinGame(U256::from(id)));
        let game = self
            .factory_as(0)
            .getGame(U256::from(id))
            .call()
            .await
            .unwrap();
        [0, 1].map(|index| Go::new(game.go, self.provider(index)))
    }

    async fn get(&self, path: &str) -> (u16, Value) {
        let response = self.server.get(path).await;
        (response.status().as_u16(), body(response).await)
    }

    async fn ok(&self, path: &str) -> Value {
        let (status, body) = self.get(path).await;
        assert_eq!(status, 200, "{body}");
        body
    }

    async fn error(&self, path: &str) -> (u16, String) {
        let (status, body) = self.get(path).await;
        (status, body["error"]["code"].as_str().unwrap().to_owned())
    }
}

fn address(value: Address) -> Value {
    serde_json::to_value(value).unwrap()
}

#[tokio::test]
async fn lists_games_newest_first() {
    let setup = Setup::new().await;
    assert_eq!(
        setup.ok("/v1/games").await,
        json!({ "total": 0, "games": [] })
    );

    setup.open(Address::ZERO, true, 0).await;
    setup.open(setup.player(1), false, 0).await;
    setup.open(Address::ZERO, true, 0).await;
    let [go, _] = setup.join(0).await;
    send!(setup.factory_as(0).withdrawGame(U256::from(2)));

    let list = setup.ok("/v1/games").await;
    assert_eq!(list["total"], 3);
    let games = list["games"].as_array().unwrap();
    assert_eq!(games.len(), 3);
    assert_eq!(games[0]["status"], "withdrawn");
    assert_eq!(
        games[1],
        json!({
            "id": 1,
            "status": "open",
            "address": null,
            "opener": address(setup.player(0)),
            "black": address(setup.player(1)),
            "white": address(setup.player(0)),
            "options": { "moveTimeLimit": 259_200, "komi": 7.5, "handicap": 0 },
        })
    );
    assert_eq!(games[2]["status"], "started");
    assert_eq!(games[2]["address"], address(*go.address()));
    assert_eq!(games[2]["white"], address(setup.player(1)));

    let page = setup.ok("/v1/games?offset=1&limit=1").await;
    assert_eq!(page["total"], 3);
    assert_eq!(page["games"], json!([games[1]]));
    let page = setup.ok("/v1/games?offset=9").await;
    assert_eq!(page["games"], json!([]));

    for query in ["limit=0", "limit=101", "offset=-1", "limit=x"] {
        assert_eq!(
            setup.error(&format!("/v1/games?{query}")).await,
            (400, "InvalidQuery".to_owned())
        );
    }
}

#[tokio::test]
async fn reads_a_game_waiting_for_an_opponent() {
    let setup = Setup::new().await;
    setup.open(Address::ZERO, true, 0).await;

    let game = setup.ok("/v1/games/0").await;
    assert_eq!(game["status"], "open");
    assert_eq!(game["black"], address(setup.player(0)));
    assert_eq!(game["white"], Value::Null);
    assert_eq!(game["state"], Value::Null);
    assert_eq!(
        setup.error("/v1/games/0/scoring").await,
        (409, "GameNotStarted".to_owned())
    );
}

#[tokio::test]
async fn reads_moves_and_captures() {
    let setup = Setup::new().await;
    setup.open(Address::ZERO, true, 0).await;
    let [black, white] = setup.join(0).await;

    let state = &setup.ok("/v1/games/0").await["state"];
    assert_eq!(state["phase"], "playing");
    assert_eq!(state["turn"], "black");
    assert_eq!(state["moveCount"], 0);
    assert_eq!(state["lastMove"], Value::Null);
    assert_eq!(state["result"], Value::Null);
    assert_eq!(state["board"], json!(vec![".".repeat(19); 19]));

    // White's stone in the corner is captured.
    send!(black.play(U256::from(1), U256::ZERO));
    send!(white.play(U256::ZERO, U256::ZERO));
    send!(black.play(U256::ZERO, U256::from(1)));

    let game = setup.ok("/v1/games/0").await;
    let state = &game["state"];
    assert_eq!(state["board"][0], format!(".B{}", ".".repeat(17)));
    assert_eq!(state["board"][1], format!("B{}", ".".repeat(18)));
    assert_eq!(state["turn"], "white");
    assert_eq!(state["moveCount"], 3);
    assert_eq!(state["captures"], json!({ "black": 1, "white": 0 }));
    assert_eq!(
        state["lastMove"],
        json!({ "type": "play", "color": "black", "x": 0, "y": 1 })
    );
    let deadline = black.turnDeadline().call().await.unwrap();
    assert_eq!(state["turnDeadline"], json!(deadline.to::<u64>()));

    send!(white.pass());
    assert_eq!(
        setup.ok("/v1/games/0").await["state"]["lastMove"],
        json!({ "type": "pass", "color": "white" })
    );
}

#[tokio::test]
async fn reads_a_handicap_game() {
    let setup = Setup::new().await;
    setup.open(Address::ZERO, true, 2).await;
    setup.join(0).await;

    let game = setup.ok("/v1/games/0").await;
    assert_eq!(game["options"]["handicap"], 2);
    assert_eq!(game["state"]["turn"], "white");
    assert_eq!(game["state"]["lastMove"], Value::Null);
    assert_eq!(game["state"]["board"].to_string().matches('B').count(), 2);
}

#[tokio::test]
async fn reads_a_game_by_the_address_of_its_contract() {
    let setup = Setup::new().await;
    setup.open(Address::ZERO, true, 0).await;
    setup.open(Address::ZERO, true, 0).await;
    let [go, _] = setup.join(1).await;

    let by_address = setup.ok(&format!("/v1/games/{}", go.address())).await;
    assert_eq!(by_address["id"], 1);
    assert_eq!(by_address, setup.ok("/v1/games/1").await);

    // A game deployed outside the factory
    let other = Go::deploy(setup.provider(0)).await.unwrap();
    let unknown = [
        other.address().to_string(),
        setup.factory.to_string(),
        Address::ZERO.to_string(),
        "0x12".to_owned(),
        "2".to_owned(),
        "-1".to_owned(),
        "abc".to_owned(),
    ];
    for id in unknown {
        for path in [format!("/v1/games/{id}"), format!("/v1/games/{id}/scoring")] {
            assert_eq!(
                setup.error(&path).await,
                (404, "NoSuchGame".to_owned()),
                "{path}"
            );
        }
    }
}

#[tokio::test]
async fn reads_the_scoring_and_the_result() {
    let setup = Setup::new().await;
    setup.open(Address::ZERO, true, 0).await;
    let [black, white] = setup.join(0).await;
    assert_eq!(
        setup.error("/v1/games/0/scoring").await,
        (409, "NotInScoringPhase".to_owned())
    );

    // White's lone stone sits in Black's corner.
    for (x, y) in [(2, 0), (2, 1), (2, 2), (1, 2), (0, 2)] {
        send!(black.play(U256::from(x), U256::from(y)));
        if (x, y) == (2, 0) {
            send!(white.play(U256::ZERO, U256::ZERO));
        } else {
            send!(white.pass());
        }
    }
    // White passed last, so this ends play.
    send!(black.pass());

    let state = &setup.ok("/v1/games/0").await["state"];
    assert_eq!(state["phase"], "scoring");
    assert_eq!(state["turn"], Value::Null);
    assert_eq!(state["turnDeadline"], Value::Null);

    send!(white.acceptScore());
    let scoring = setup.ok("/v1/games/0/scoring").await;
    assert_eq!(scoring["moveCount"], 11);
    assert_eq!(scoring["score"], json!({ "black": 361.0, "white": 7.5 }));
    assert_eq!(scoring["dead"], json!([{ "x": 0, "y": 0 }]));
    assert_eq!(
        scoring["accepted"],
        json!({ "black": false, "white": true })
    );
    let deadline = black.scoringDeadline().call().await.unwrap();
    assert_eq!(scoring["deadline"], json!(deadline.to::<u64>()));

    send!(black.acceptScore());
    let state = &setup.ok("/v1/games/0").await["state"];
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
async fn reads_a_resignation() {
    let setup = Setup::new().await;
    setup.open(Address::ZERO, false, 0).await;
    let [white, _] = setup.join(0).await;
    send!(white.resign());

    assert_eq!(
        setup.ok("/v1/games/0").await["state"]["result"],
        json!({ "outcome": "blackWins", "reason": "resignation", "score": null })
    );
}

#[tokio::test]
async fn reads_fail_when_the_node_is_down() {
    let setup = Setup::new().await;
    let Setup { node, server, .. } = setup;
    drop(node);

    for path in ["/v1/games", "/v1/games/0", "/v1/games/0/scoring"] {
        let response = server.get(path).await;
        assert_eq!(response.status(), 503);
        assert_eq!(body(response).await["error"]["code"], "NodeUnavailable");
    }
}
