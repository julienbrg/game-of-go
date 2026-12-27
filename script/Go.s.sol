// SPDX-License-Identifier: GPL-3.0
pragma solidity ^0.8.39;

import {Script, console2} from "forge-std/Script.sol";
import {GoFactory} from "../src/GoFactory.sol";

contract DeployGoFactory is Script {
    function run() external returns (GoFactory factory) {
        vm.startBroadcast();
        factory = new GoFactory();
        vm.stopBroadcast();

        console2.log("GoFactory deployed at:", address(factory));
        console2.log("Go implementation:", address(factory.implementation()));
    }
}
