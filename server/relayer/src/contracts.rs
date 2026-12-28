//! Bindings generated from Foundry's output: run `forge build` in `contracts/` first.
//! Each contract has its own module, because `GoFactory`'s ABI also defines types under `Go`.

pub mod go {
    alloy::sol!(
        #[sol(rpc)]
        Go,
        "../../contracts/out/Go.sol/Go.json"
    );
}

pub mod go_factory {
    alloy::sol!(
        #[sol(rpc)]
        GoFactory,
        "../../contracts/out/GoFactory.sol/GoFactory.json"
    );
}
