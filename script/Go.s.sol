// SPDX-License-Identifier: GPL-3.0
pragma solidity ^0.8.39;

import {Script, console2} from "forge-std/Script.sol";
import {Go} from "../src/Go.sol";

contract DeployGo is Script {
    function run() external returns (Go go) {
        address black = vm.envAddress("BLACK_ADDRESS");
        address white = vm.envAddress("WHITE_ADDRESS");
        uint256 moveTimeLimit = vm.envOr("MOVE_TIME_LIMIT", uint256(3 days));
        uint256 komiX2 = vm.envOr("KOMI_X2", uint256(15));
        uint256 handicap = vm.envOr("HANDICAP", uint256(0));

        vm.startBroadcast();
        go = new Go(black, white, Go.Options({moveTimeLimit: moveTimeLimit, komiX2: komiX2, handicap: handicap}));
        vm.stopBroadcast();

        console2.log("Go deployed at:", address(go));
        console2.log("Black:", black);
        console2.log("White:", white);
        console2.log("Move time limit, in seconds:", moveTimeLimit);
        console2.log("Komi, in half-points:", komiX2);
        console2.log("Handicap stones:", handicap);
    }
}
