// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { ElsewhereVault } from "../../src/ElsewhereVault.sol";
import { Replayer } from "../../src/testnet/Replayer.sol";
import { TestToken } from "../../src/testnet/TestToken.sol";

/// @notice An ELSEWHERE vault that trusts the code-watching watcher (deployments/copies/5318007.json), holding
/// positions in the two Uniswap v3 pools of this network's Balancer-replay family, and the Replayer's stand-ins for
/// the two copies of the Balancer V2 Vault drained on 3 Nov 2025 (BEX on Berachain, Beets on Sonic). No watcher lists
/// those stand-ins by address. Env: PRIVATE_KEY, CALLBACK_FUNDING (wei, default 0.01 ether).
/// Writes deployments/copies/<chainid>.json.
contract DeployCopiesVault is Script {
    function _proxy() internal view returns (address) {
        if (block.chainid == 84532) return 0x476F44b11F5C942c58f4c8E3d0300E5710743585;
        if (block.chainid == 1301) return 0x775c9B990ADe401060B78D0e98684eEf8d2466C1;
        revert("unsupported chain");
    }

    function _spacing(uint24 fee) internal pure returns (int24) {
        if (fee == 100) return 1;
        if (fee == 500) return 10;
        if (fee == 3000) return 60;
        return 200;
    }

    function _stand(Replayer replayer, string memory fixture) internal returns (address) {
        string memory json = vm.readFile(string.concat(vm.projectRoot(), "/test/fixtures/", fixture, ".json"));
        uint256 origin = vm.parseJsonUint(json, ".originChainId");
        address[] memory origins = vm.parseJsonAddressArray(json, ".origin");
        address[] memory one = new address[](1);
        one[0] = origins[0];
        if (replayer.emitterFor(origin, origins[0]) == address(0)) replayer.prepare(origin, one);
        return replayer.emitterFor(origin, origins[0]);
    }

    function run() external {
        string memory root = vm.projectRoot();
        string memory dep = vm.readFile(string.concat(root, "/deployments/", vm.toString(block.chainid), ".json"));
        address watcher =
            vm.parseJsonAddress(vm.readFile(string.concat(root, "/deployments/copies/5318007.json")), ".watcher");
        address npm = vm.parseJsonAddress(dep, ".npm");
        address[] memory pools = vm.parseJsonAddressArray(dep, ".balancerReplayPools");
        Replayer replayer = Replayer(vm.parseJsonAddress(dep, ".replayer"));
        uint256 funding = vm.envOr("CALLBACK_FUNDING", uint256(0.01 ether));
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address me = vm.addr(pk);

        vm.startBroadcast(pk);
        ElsewhereVault vault = new ElsewhereVault(_proxy(), watcher, npm, 30, 0.001 ether);
        for (uint256 i; i < pools.length; ++i) {
            (bool ok0, bytes memory r0) = pools[i].staticcall(abi.encodeWithSignature("token0()"));
            (bool ok1, bytes memory r1) = pools[i].staticcall(abi.encodeWithSignature("token1()"));
            (bool ok2, bytes memory r2) = pools[i].staticcall(abi.encodeWithSignature("fee()"));
            require(ok0 && ok1 && ok2, "not a pool");
            TestToken t0 = TestToken(abi.decode(r0, (address)));
            TestToken t1 = TestToken(abi.decode(r1, (address)));
            int24 s = _spacing(uint24(abi.decode(r2, (uint256))));
            t0.mint(me, 20_000 ether);
            t1.mint(me, 20_000 ether);
            t0.approve(address(vault), type(uint256).max);
            t1.approve(address(vault), type(uint256).max);
            vault.listPool(pools[i], 1, -s * 50, s * 50);
            vault.deposit(pools[i], 10_000 ether, 10_000 ether, 0, 0);
        }
        vault.fundCallbacks{ value: funding }();
        address bex = _stand(replayer, "replay_bex_berachain");
        address beets = _stand(replayer, "replay_beets_sonic");
        vm.stopBroadcast();

        string memory k = "copies";
        vm.serializeUint(k, "chainId", block.chainid);
        vm.serializeAddress(k, "watcher", watcher);
        vm.serializeAddress(k, "vault", address(vault));
        vm.serializeAddress(k, "pools", pools);
        vm.serializeAddress(k, "replayer", address(replayer));
        vm.serializeAddress(k, "bexStandIn", bex);
        string memory out = vm.serializeAddress(k, "beetsStandIn", beets);
        vm.writeJson(out, string.concat(root, "/deployments/copies/", vm.toString(block.chainid), ".json"));
        console2.log("vault", address(vault));
        console2.log("bex stand-in", bex);
        console2.log("beets stand-in", beets);
    }
}
