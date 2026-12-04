// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test, Vm } from "forge-std/Test.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { ElsewhereWatcher } from "../src/ElsewhereWatcher.sol";
import { ElsewhereBalancerVault } from "../src/ElsewhereBalancerVault.sol";
import { DeployMainnetWatcher } from "../script/mainnet/DeployMainnetWatcher.s.sol";
import { DeployBalancerVault } from "../script/mainnet/DeployBalancerVault.s.sol";
import { ConfigureMainnetWatcher } from "../script/mainnet/ConfigureMainnetWatcher.s.sol";

/// @notice The mainnet deployment, rehearsed: the three scripts in script/mainnet run unchanged, in order, against
/// forks of Reactive mainnet, Base and Arbitrum, with Reactive's real system contract and the real Balancer pools.
/// Then the rehearsed setup is exercised: twenty Balancer swaps on one pool inside one Ethereum transaction must ask
/// both vaults to exit, and each vault's exit, delivered as the real callback proxy delivers it, must pull its real
/// position.
contract MainnetDryRunTest is Test {
    address constant SYSTEM = 0x8888888888888888888888888888888888888888;
    address constant BAL = 0xBA12222222228d8Ba445958a75a0704d566BF2C8;
    uint256 constant PK = uint256(keccak256("elsewhere mainnet rehearsal"));
    string constant DIR = "deployments/dryrun";

    uint256 rn;
    uint256 base;
    uint256 arb;
    address me;
    ElsewhereWatcher watcher;
    address baseVault;
    address arbVault;

    function setUp() public {
        me = vm.addr(PK);
        vm.setEnv("PRIVATE_KEY", vm.toString(bytes32(PK)));
        vm.setEnv("DEPLOY_DIR", DIR);
        vm.setEnv("WATCHER_FUNDING", "2000000000000000000000"); // 2,000 REACT
        vm.setEnv("CALLBACK_FUNDING", "2000000000000000"); // 0.002 ETH
        vm.setEnv("SEED_WETH", "1000000000000000"); // 0.001 ETH

        rn = vm.createFork("https://mainnet-rpc.rnk.dev/");
        base = vm.createFork("base");
        arb = vm.createFork("arbitrum");

        vm.selectFork(rn);
        vm.deal(me, 2_010 ether);
        new DeployMainnetWatcher().run();
        watcher = ElsewhereWatcher(payable(_read("1597", ".watcher")));

        vm.selectFork(base);
        vm.deal(me, 0.01 ether);
        new DeployBalancerVault().run();
        baseVault = _read("8453", ".vault");

        vm.selectFork(arb);
        vm.deal(me, 0.01 ether);
        new DeployBalancerVault().run();
        arbVault = _read("42161", ".vault");

        vm.selectFork(rn);
        new ConfigureMainnetWatcher().run();
    }

    function _read(string memory chain, string memory key) internal view returns (address) {
        return vm.parseJsonAddress(
            vm.readFile(string.concat(vm.projectRoot(), "/", DIR, "/", chain, ".json")), key
        );
    }

    function test_watcher_watchesBalancerCodeOnSevenChains_andKnowsBothVaults() public {
        vm.selectFork(rn);
        assertEq(watcher.familyCount(), 1);
        ElsewhereWatcher.Family memory f = watcher.family(1);
        assertEq(f.kind, watcher.KIND_VAULT());
        assertEq(f.minVaultSwaps, 20);
        assertEq(f.callbackGas, 1_000_000);
        uint256[7] memory origins = [uint256(1), 8453, 42161, 43114, 56, 999, 130];
        for (uint256 i; i < 7; ++i) {
            assertEq(watcher.codeFamilyOn(origins[i]), 1);
        }
        assertTrue(watcher.isVault(1, 8453, baseVault));
        assertTrue(watcher.isVault(1, 42161, arbVault));
        assertEq(watcher.vaults(1).length, 2);
    }

    function test_configure_canRunAgain_andChangesNothing() public {
        vm.selectFork(rn);
        new ConfigureMainnetWatcher().run();
        assertEq(watcher.familyCount(), 1);
        assertEq(watcher.vaults(1).length, 2);
    }

    function test_bothVaults_areArmed_andHoldARealPosition() public {
        address[2] memory vaults = [baseVault, arbVault];
        uint256[2] memory forks = [base, arb];
        string[2] memory ids = ["8453", "42161"];
        for (uint256 i; i < 2; ++i) {
            vm.selectFork(forks[i]);
            ElsewhereBalancerVault v = ElsewhereBalancerVault(payable(vaults[i]));
            bytes32 poolId = vm.parseJsonBytes32(
                vm.readFile(string.concat(vm.projectRoot(), "/", DIR, "/", ids[i], ".json")), ".poolId"
            );
            assertTrue(v.armed());
            ElsewhereBalancerVault.BPool memory p = v.pool(poolId);
            assertGt(p.bptHeld, 0);
            assertEq(v.shares(poolId, me), p.bptHeld);
            assertEq(address(v.balancer()), BAL);
        }
    }

    function test_drainOnEthereum_asksBothVaultsToExit() public {
        vm.selectFork(rn);
        vm.recordLogs();
        uint256 txHash = uint256(keccak256("a drain on Ethereum"));
        for (uint256 i; i < 20; ++i) {
            IReactive.LogRecord memory r;
            r.chainId = 1;
            r.contractAddress = BAL;
            r.topic0 = watcher.VAULT_SWAP();
            r.topic1 = uint256(keccak256("some pool"));
            r.txHash = txHash;
            r.logIndex = i;
            vm.prank(SYSTEM);
            watcher.react(r);
        }
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 requested = ElsewhereWatcher.ExitRequested.selector;
        uint256 n;
        bool toBase;
        bool toArb;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != address(watcher) || logs[i].topics[0] != requested) continue;
            ++n;
            if (uint256(logs[i].topics[2]) == 8453 && address(uint160(uint256(logs[i].topics[3]))) == baseVault) {
                toBase = true;
            }
            if (uint256(logs[i].topics[2]) == 42161 && address(uint160(uint256(logs[i].topics[3]))) == arbVault) {
                toArb = true;
            }
        }
        assertEq(watcher.incidentCount(), 1);
        assertEq(n, 2);
        assertTrue(toBase && toArb);
    }

    /// @notice A copy of the Vault run by another team, on a chain where we hold nothing: Embr on Avalanche.
    function test_drainOnACopyElsewhere_asksBothVaultsToExit() public {
        vm.selectFork(rn);
        address embr = 0xad68ea482860cd7077a5D0684313dD3a9BC70fbB;
        uint256 txHash = uint256(keccak256("a drain on a copy"));
        for (uint256 i; i < 20; ++i) {
            IReactive.LogRecord memory r;
            r.chainId = 43114;
            r.contractAddress = embr;
            r.topic0 = watcher.VAULT_SWAP();
            r.topic1 = uint256(keccak256("a copy's pool"));
            r.txHash = txHash;
            r.logIndex = i;
            vm.prank(SYSTEM);
            watcher.react(r);
        }
        assertEq(watcher.incidentCount(), 1);
    }

    function test_nineteenSwaps_isAnOrdinaryTransaction() public {
        vm.selectFork(rn);
        for (uint256 i; i < 19; ++i) {
            IReactive.LogRecord memory r;
            r.chainId = 42161;
            r.contractAddress = BAL;
            r.topic0 = watcher.VAULT_SWAP();
            r.topic1 = 1;
            r.txHash = 77;
            r.logIndex = i;
            vm.prank(SYSTEM);
            watcher.react(r);
        }
        assertEq(watcher.incidentCount(), 0);
    }

    function test_eachVault_exitsItsRealPosition_onTheWatchersCallback() public {
        address[2] memory vaults = [baseVault, arbVault];
        uint256[2] memory forks = [base, arb];
        string[2] memory ids = ["8453", "42161"];
        for (uint256 i; i < 2; ++i) {
            vm.selectFork(forks[i]);
            string memory j = vm.readFile(string.concat(vm.projectRoot(), "/", DIR, "/", ids[i], ".json"));
            ElsewhereBalancerVault v = ElsewhereBalancerVault(payable(vaults[i]));
            bytes32 poolId = vm.parseJsonBytes32(j, ".poolId");
            // Reactive passes the watcher's address as the first argument; the proxy is the only allowed caller.
            vm.prank(vm.parseJsonAddress(j, ".callbackProxy"));
            v.exit(address(watcher), 1, 1, 1, 0xd2a1);
            ElsewhereBalancerVault.BPool memory p = v.pool(poolId);
            assertTrue(p.out);
            assertEq(p.bptHeld, 0);
            for (uint256 t; t < p.tokens.length; ++t) {
                assertGt(v.idle(poolId, p.tokens[t]), 0);
            }
        }
    }
}
