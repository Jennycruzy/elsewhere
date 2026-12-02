// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { ElsewhereVault } from "../src/ElsewhereVault.sol";
import { TestToken } from "../src/testnet/TestToken.sol";
import { PatternAttacker } from "../src/testnet/PatternAttacker.sol";
import { Replayer } from "../src/testnet/Replayer.sol";
import { IUniswapV3Factory, IUniswapV3Pool } from "../src/interfaces/IUniswapV3.sol";

/// @notice Deploys everything ELSEWHERE needs on one test network (Base Sepolia or Unichain Sepolia): three test
/// tokens; real Uniswap v3 pools of them in four families; the vault listing every pool, a seed deposit in each, and
/// prepaid callback fees; the pattern attacker; and the replayer with stand-in emitters for the three real attacks.
///   family 1  live drain-pattern races: four pools (A/B, every fee tier), the attacker's targets
///   family 2  Kyber replay races: A/C 0.05 % and 0.3 %
///   family 3  Balancer replay races: A/C 0.01 % and 1 %
///   family 4  CrossCurve replay races: B/C 0.05 % and 0.3 %
/// Env: PRIVATE_KEY, WATCHER (the ElsewhereWatcher on Lasna), CALLBACK_FUNDING (wei). Writes deployments/<chainid>.json.
contract DeployChain is Script {
    uint160 constant PRICE_ONE = 79228162514264337593543950336;
    uint256 constant FAMILIES = 4;

    struct Net {
        address factory;
        address npm;
        address proxy;
        string name;
    }

    struct Replay {
        string fixture;
        uint256 familyId;
    }

    TestToken[3] tokens;
    address[][5] familyPools;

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

    function _spacing(uint24 fee) internal pure returns (int24) {
        if (fee == 100) return 1;
        if (fee == 500) return 10;
        if (fee == 3000) return 60;
        return 200;
    }

    function _pool(Net memory n, ElsewhereVault vault, uint256 fam, uint256 x, uint256 y, uint24 fee) internal {
        (address t0, address t1) = address(tokens[x]) < address(tokens[y])
            ? (address(tokens[x]), address(tokens[y]))
            : (address(tokens[y]), address(tokens[x]));
        address p = IUniswapV3Factory(n.factory).createPool(t0, t1, fee);
        IUniswapV3Pool(p).initialize(PRICE_ONE);
        int24 s = _spacing(fee);
        vault.listPool(p, fam, -s * 50, s * 50);
        vault.deposit(p, 10_000 ether, 10_000 ether, 0, 0);
        familyPools[fam].push(p);
    }

    function _replayEmitters(Replayer replayer, string memory fixture) internal returns (address[] memory out) {
        string memory json = vm.readFile(string.concat(vm.projectRoot(), "/test/fixtures/", fixture, ".json"));
        uint256 origin = vm.parseJsonUint(json, ".originChainId");
        address[] memory origins = vm.parseJsonAddressArray(json, ".origin");
        replayer.prepare(origin, origins);
        address[] memory tmp = new address[](origins.length);
        uint256 n;
        for (uint256 i; i < origins.length; ++i) {
            address e = replayer.emitterFor(origin, origins[i]);
            bool seen;
            for (uint256 j; j < n; ++j) {
                if (tmp[j] == e) seen = true;
            }
            if (!seen) tmp[n++] = e;
        }
        out = new address[](n);
        for (uint256 i; i < n; ++i) {
            out[i] = tmp[i];
        }
    }

    function run() external {
        Net memory n = net();
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address me = vm.addr(pk);
        address watcher = vm.envAddress("WATCHER");
        uint256 funding = vm.envOr("CALLBACK_FUNDING", uint256(0.02 ether));

        vm.startBroadcast(pk);
        tokens[0] = new TestToken("Elsewhere Test A", "eTA", 1000 ether, 1 hours);
        tokens[1] = new TestToken("Elsewhere Test B", "eTB", 1000 ether, 1 hours);
        tokens[2] = new TestToken("Elsewhere Test C", "eTC", 1000 ether, 1 hours);
        ElsewhereVault vault = new ElsewhereVault(n.proxy, watcher, n.npm, 30, 0.001 ether);
        for (uint256 i; i < 3; ++i) {
            tokens[i].mint(me, 10_000_000 ether);
            tokens[i].approve(address(vault), type(uint256).max);
        }
        _pool(n, vault, 1, 0, 1, 100);
        _pool(n, vault, 1, 0, 1, 500);
        _pool(n, vault, 1, 0, 1, 3000);
        _pool(n, vault, 1, 0, 1, 10000);
        _pool(n, vault, 2, 0, 2, 500);
        _pool(n, vault, 2, 0, 2, 3000);
        _pool(n, vault, 3, 0, 2, 100);
        _pool(n, vault, 3, 0, 2, 10000);
        _pool(n, vault, 4, 1, 2, 500);
        _pool(n, vault, 4, 1, 2, 3000);
        vault.fundCallbacks{ value: funding }();

        PatternAttacker attacker = new PatternAttacker(n.npm);
        tokens[0].mint(address(attacker), 1_000_000 ether);
        tokens[1].mint(address(attacker), 1_000_000 ether);
        Replayer replayer = new Replayer();
        address[] memory kyber = _replayEmitters(replayer, "replay_kyber_base");
        address[] memory balancer = _replayEmitters(replayer, "replay_balancer_eth");
        address[] memory crosscurve = _replayEmitters(replayer, "replay_crosscurve_eth");
        vm.stopBroadcast();

        string memory k = "chain";
        vm.serializeString(k, "network", n.name);
        vm.serializeUint(k, "chainId", block.chainid);
        vm.serializeAddress(k, "callbackProxy", n.proxy);
        vm.serializeAddress(k, "npm", n.npm);
        vm.serializeAddress(k, "factory", n.factory);
        vm.serializeAddress(k, "tokenA", address(tokens[0]));
        vm.serializeAddress(k, "tokenB", address(tokens[1]));
        vm.serializeAddress(k, "tokenC", address(tokens[2]));
        vm.serializeAddress(k, "pools", familyPools[1]);
        vm.serializeAddress(k, "kyberReplayPools", familyPools[2]);
        vm.serializeAddress(k, "balancerReplayPools", familyPools[3]);
        vm.serializeAddress(k, "crosscurveReplayPools", familyPools[4]);
        vm.serializeAddress(k, "kyberReplayEmitters", kyber);
        vm.serializeAddress(k, "balancerReplayEmitters", balancer);
        vm.serializeAddress(k, "crosscurveReplayEmitters", crosscurve);
        vm.serializeAddress(k, "vault", address(vault));
        vm.serializeAddress(k, "patternAttacker", address(attacker));
        vm.serializeAddress(k, "replayer", address(replayer));
        string memory out = vm.serializeAddress(k, "watcher", watcher);
        vm.writeJson(out, string.concat(vm.projectRoot(), "/deployments/", vm.toString(block.chainid), ".json"));
        console2.log("vault", address(vault));
    }
}
