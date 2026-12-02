// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { ElsewhereVault } from "../src/ElsewhereVault.sol";
import { TestToken } from "../src/testnet/TestToken.sol";
import { PatternAttacker } from "../src/testnet/PatternAttacker.sol";
import { Replayer } from "../src/testnet/Replayer.sol";
import { IUniswapV3Factory, IUniswapV3Pool } from "../src/interfaces/IUniswapV3.sol";

/// @notice Deploys everything ELSEWHERE needs on one test network (Base Sepolia or Unichain Sepolia):
/// two test tokens, four real Uniswap v3 pools of them (one per fee tier) that form the watched family, the vault
/// listing all four, a seed deposit, prepaid callback fees, the pattern attacker and the replayer.
/// Env: PRIVATE_KEY, WATCHER (the ElsewhereWatcher on Lasna), FAMILY_ID (default 1), CALLBACK_FUNDING (wei).
/// Writes deployments/<chainid>.json.
contract DeployChain is Script {
    uint160 constant PRICE_ONE = 79228162514264337593543950336;

    struct Net {
        address factory;
        address npm;
        address proxy;
        string name;
    }

    function net() internal view returns (Net memory n) {
        if (block.chainid == 84532) {
            return Net(
                0x4752ba5DBc23f44D87826276BF6Fd6b1C372aD24,
                0x27F971cb582BF9E50F397e4d29a5C7A34f11faA2,
                0x476F44b11F5C942c58f4c8E3d0300E5710743585,
                "base-sepolia"
            );
        }
        if (block.chainid == 1301) {
            return Net(
                0x1F98431c8aD98523631AE4a59f267346ea31F984,
                0xB7F724d6dDDFd008eFf5cc2834edDE5F9eF0d075,
                0x775c9B990ADe401060B78D0e98684eEf8d2466C1,
                "unichain-sepolia"
            );
        }
        revert("unsupported chain");
    }

    function run() external {
        Net memory n = net();
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address me = vm.addr(pk);
        address watcher = vm.envAddress("WATCHER");
        uint256 familyId = vm.envOr("FAMILY_ID", uint256(1));
        uint256 funding = vm.envOr("CALLBACK_FUNDING", uint256(0.02 ether));

        vm.startBroadcast(pk);
        TestToken ta = new TestToken("Elsewhere Test A", "eTA", 1000 ether, 1 hours);
        TestToken tb = new TestToken("Elsewhere Test B", "eTB", 1000 ether, 1 hours);
        (address t0, address t1) = address(ta) < address(tb) ? (address(ta), address(tb)) : (address(tb), address(ta));

        uint24[4] memory fees = [uint24(100), 500, 3000, 10000];
        int24[4] memory spacing = [int24(1), 10, 60, 200];
        address[4] memory pools;
        for (uint256 i; i < 4; ++i) {
            pools[i] = IUniswapV3Factory(n.factory).createPool(t0, t1, fees[i]);
            IUniswapV3Pool(pools[i]).initialize(PRICE_ONE);
        }

        ElsewhereVault vault = new ElsewhereVault(n.proxy, watcher, n.npm, 30, 0.001 ether);
        for (uint256 i; i < 4; ++i) {
            vault.listPool(pools[i], familyId, -spacing[i] * 50, spacing[i] * 50);
        }
        ta.mint(me, 10_000_000 ether);
        tb.mint(me, 10_000_000 ether);
        ta.approve(address(vault), type(uint256).max);
        tb.approve(address(vault), type(uint256).max);
        for (uint256 i; i < 4; ++i) {
            vault.deposit(pools[i], 10_000 ether, 10_000 ether, 0, 0);
        }
        vault.fundCallbacks{ value: funding }();

        PatternAttacker attacker = new PatternAttacker(n.npm);
        ta.mint(address(attacker), 1_000_000 ether);
        tb.mint(address(attacker), 1_000_000 ether);
        Replayer replayer = new Replayer();
        vm.stopBroadcast();

        string memory k = "chain";
        vm.serializeString(k, "network", n.name);
        vm.serializeUint(k, "chainId", block.chainid);
        vm.serializeAddress(k, "callbackProxy", n.proxy);
        vm.serializeAddress(k, "npm", n.npm);
        vm.serializeAddress(k, "factory", n.factory);
        vm.serializeAddress(k, "tokenA", address(ta));
        vm.serializeAddress(k, "tokenB", address(tb));
        address[] memory list = new address[](4);
        for (uint256 i; i < 4; ++i) {
            list[i] = pools[i];
        }
        vm.serializeAddress(k, "pools", list);
        vm.serializeAddress(k, "vault", address(vault));
        vm.serializeAddress(k, "patternAttacker", address(attacker));
        vm.serializeAddress(k, "replayer", address(replayer));
        vm.serializeUint(k, "familyId", familyId);
        string memory out = vm.serializeAddress(k, "watcher", watcher);
        vm.writeJson(out, string.concat(vm.projectRoot(), "/deployments/", vm.toString(block.chainid), ".json"));
        console2.log("vault", address(vault));
    }
}
