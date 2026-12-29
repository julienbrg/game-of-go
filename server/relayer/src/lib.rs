pub mod actions;
pub mod contracts;
pub mod games;

use std::{future::Future, sync::Arc, time::Duration};

use alloy::{
    eips::BlockNumberOrTag,
    network::EthereumWallet,
    primitives::{Address, B256, ChainId},
    providers::{DynProvider, Provider, ProviderBuilder},
    signers::local::PrivateKeySigner,
    transports::{TransportResult, http::reqwest::Url},
};
use tokio::sync::Mutex;

const MAINNET: ChainId = 1;
const NODE_TIMEOUT: Duration = Duration::from_secs(5);

/// Transport errors can contain the node's URL, and so an API key. They are
/// reduced to `NodeUnavailable` here, so that they never reach a log.
#[derive(Debug, thiserror::Error, PartialEq, Eq)]
pub enum ChainError {
    #[error("the server doesn't run on mainnet")]
    Mainnet,
    #[error("the node is on chain {actual}, not {expected}")]
    WrongChain { expected: ChainId, actual: ChainId },
    #[error("there is no contract at the factory address {0}")]
    NoFactory(Address),
    #[error("the node is unreachable or returned an error")]
    NodeUnavailable,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct LatestBlock {
    pub number: u64,
    pub hash: B256,
    /// Unix seconds
    pub timestamp: u64,
}

#[derive(Clone)]
pub struct Chain {
    provider: DynProvider,
    id: ChainId,
    factory: Address,
    /// Held from the checks before a transaction until it is mined
    writes: Arc<Mutex<()>>,
}

impl Chain {
    /// Connects to a node, and checks its chain and the factory. Transactions
    /// can be sent from the accounts of `signers`.
    pub async fn connect(
        rpc_url: Url,
        expected: ChainId,
        factory: Address,
        signers: [PrivateKeySigner; 2],
    ) -> Result<Self, ChainError> {
        let [first, second] = signers;
        let mut wallet = EthereumWallet::new(first);
        wallet.register_signer(second);
        // The default fillers count nonces on their own. That count is wrong for good
        // after a failure, or once an account is also used outside the server.
        let provider = ProviderBuilder::default()
            .with_gas_estimation()
            .with_simple_nonce_management()
            .fetch_chain_id()
            .wallet(wallet)
            .connect_http(rpc_url)
            .erased();

        let actual = request(async { provider.get_chain_id().await }).await?;
        if expected == MAINNET || actual == MAINNET {
            return Err(ChainError::Mainnet);
        }
        if actual != expected {
            return Err(ChainError::WrongChain { expected, actual });
        }
        if request(async { provider.get_code_at(factory).await })
            .await?
            .is_empty()
        {
            return Err(ChainError::NoFactory(factory));
        }

        Ok(Self {
            provider,
            id: actual,
            factory,
            writes: Arc::default(),
        })
    }

    pub fn id(&self) -> ChainId {
        self.id
    }

    pub async fn latest_block(&self) -> Result<LatestBlock, ChainError> {
        let block = request(async {
            self.provider
                .get_block_by_number(BlockNumberOrTag::Latest)
                .await
        })
        .await?
        .ok_or(ChainError::NodeUnavailable)?;

        Ok(LatestBlock {
            number: block.header.number,
            hash: block.header.hash,
            timestamp: block.header.timestamp,
        })
    }
}

async fn request<T>(call: impl Future<Output = TransportResult<T>>) -> Result<T, ChainError> {
    tokio::time::timeout(NODE_TIMEOUT, call)
        .await
        .map_err(|_| ChainError::NodeUnavailable)?
        .map_err(|_| ChainError::NodeUnavailable)
}
