// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { ReactiveTest } from "reactive-test-lib/ReactiveTest.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { ElsewhereWatcher } from "../src/ElsewhereWatcher.sol";

/// @notice Gas of the watcher's heaviest `react()` against Reactive's real Omni system contract. Reactive caps a
/// reactive transaction at 900,000 gas; the alarm call that fans out exits is the heaviest one. The ordinary-log
/// numbers are what the watcher pays on every swap in a watched pool, and feed the cost study.
contract WatcherGasRealSystemTest is ReactiveTest {
    address constant SYSTEM = 0x8888888888888888888888888888888888888888;
    uint256 constant REACTIVE = 5318007;
    uint256 constant A = 84532;

    ElsewhereWatcher watcher;
    uint256 fam;
    uint256 logSeq;

    function setUp() public {
        _reactiveSetUp(REACTIVE);
        _registerChain(A);
        watcher = new ElsewhereWatcher();
        _registerContract(REACTIVE, address(watcher));
        fam = watcher.addFamily(watcher.KIND_CL(), 3, 2, 0, 60, 2_000_000);
        for (uint256 i = 1; i <= 3; ++i) {
            watcher.watch(fam, A, address(uint160(0x1000 + i)));
        }
    }

    function _worstReact(uint256 vaultCount) internal returns (uint256 worst) {
        for (uint256 i; i < vaultCount; ++i) {
            watcher.addVault(fam, 1000 + i, address(uint160(0xC000 + i)));
        }
        uint256 txHash = uint256(keccak256(abi.encode("gas", vaultCount)));
        uint256[4] memory topics = [watcher.CL_MINT(), watcher.CL_SWAP(), watcher.CL_SWAP(), watcher.CL_BURN()];
        for (uint256 p = 1; p <= 3; ++p) {
            for (uint256 j; j < 4; ++j) {
                IReactive.LogRecord memory r;
                r.chainId = A;
                r.contractAddress = address(uint160(0x1000 + p));
                r.topic0 = topics[j];
                r.txHash = txHash;
                r.logIndex = ++logSeq;
                vm.prank(SYSTEM);
                uint256 g = gasleft();
                watcher.react(r);
                g -= gasleft();
                if (g > worst) worst = g;
            }
        }
        assertEq(watcher.incidentCount(), 1);
    }

    function test_gas_alarmWith2Vaults() public {
        uint256 g = _worstReact(2);
        emit log_named_uint("worst react() gas, 2 vaults", g);
        assertLt(g, 400_000);
    }

    function test_gas_alarmWith4Vaults() public {
        uint256 g = _worstReact(4);
        emit log_named_uint("worst react() gas, 4 vaults", g);
        assertLt(g, 900_000);
    }

    function test_gas_alarmWithMaxVaults() public {
        uint256 g = _worstReact(watcher.MAX_VAULTS_PER_FAMILY());
        emit log_named_uint("worst react() gas, max vaults", g);
        assertLt(g, 900_000);
    }

    function _one(address emitter, uint256 topic0, uint256 topic1) internal returns (uint256 g) {
        IReactive.LogRecord memory r;
        r.chainId = A;
        r.contractAddress = emitter;
        r.topic0 = topic0;
        r.topic1 = topic1;
        r.txHash = uint256(keccak256(abi.encode("one", ++logSeq)));
        r.logIndex = logSeq;
        vm.prank(SYSTEM);
        g = gasleft();
        watcher.react(r);
        g -= gasleft();
    }

    /// @notice One swap on a watched pool in a fresh tx: the everyday cost per delivered log.
    function test_gas_ordinarySwapOnAWatchedPool() public {
        uint256 g = _one(address(0x1001), watcher.CL_SWAP(), 0);
        emit log_named_uint("react() gas, ordinary pool swap", g);
        assertLt(g, 100_000);
    }

    function test_gas_ordinaryVaultSwap() public {
        uint256 v = watcher.addFamily(watcher.KIND_VAULT(), 0, 0, 20, 60, 2_000_000);
        watcher.watch(v, A, address(0xBA1));
        uint256 g = _one(address(0xBA1), watcher.VAULT_SWAP(), uint256(keccak256("pool")));
        emit log_named_uint("react() gas, ordinary Balancer swap", g);
        assertLt(g, 100_000);
    }

    function test_gas_tripwireAlarmWith4Vaults() public {
        uint256 t = watcher.addTripwireFamily(uint256(keccak256("Tripped()")), 1, 60, 4_000_000);
        watcher.watch(t, A, address(0x7E1));
        for (uint256 i; i < 4; ++i) {
            watcher.addVault(t, 2000 + i, address(uint160(0xD000 + i)));
        }
        uint256 g = _one(address(0x7E1), uint256(keccak256("Tripped()")), 0);
        emit log_named_uint("react() gas, tripwire alarm, 4 vaults", g);
        assertEq(watcher.incidentCount(), 1);
        assertLt(g, 900_000);
    }
}
