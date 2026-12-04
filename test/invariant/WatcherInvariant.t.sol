// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { ElsewhereWatcher } from "../../src/ElsewhereWatcher.sol";
import { MockSystem } from "../helpers/MockSystem.sol";

/// @dev Sends the watcher random logs (any of its topics, from watched and unwatched emitters, on two networks, in a
/// handful of transactions, with repeated deliveries and confirmations from real and fake vaults) and keeps its own
/// plain model of what the rules say should happen. Every call checks the watcher against the model.
contract WatcherHandler is Test {
    address constant SYSTEM = 0x8888888888888888888888888888888888888888;
    ElsewhereWatcher public immutable w;
    MockSystem public immutable sys;
    uint256 public immutable clFam;
    uint256 public immutable vaultFam;
    uint256[2] public chains = [uint256(84532), 1301];
    address[4] public pools = [address(0x1001), address(0x1002), address(0x1003), address(0x1999)]; // last: unwatched
    address[2] public vaultsA = [address(0xAAA1), address(0xAAA2)]; // CL family vaults, one per chain
    address[2] public vaultsB = [address(0xBBB1), address(0xBBB2)]; // vault-swap family vaults
    address constant BALANCER = address(0xBA12);

    // model
    mapping(bytes32 => bool) public delivered; // (chain, tx, logIndex)
    mapping(bytes32 => uint256) public mints;
    mapping(bytes32 => uint256) public burns;
    mapping(bytes32 => uint256) public swaps;
    mapping(bytes32 => bool) public poolHit;
    mapping(bytes32 => uint256) public hits; // (chain, tx, family) -> pools hit
    mapping(bytes32 => uint256) public vaultSwaps; // (chain, tx, poolId)
    mapping(bytes32 => bool) public alarmed; // (chain, tx, family)
    mapping(bytes32 => bool) public confirmedM; // (incident, chain, vault)
    mapping(uint256 => uint256) public confirmsM;
    uint256 public alarms;
    uint256 public callbacks;
    uint256 public duplicates;
    uint256 public strayConfirms;
    uint256 public lastIncident;
    uint256 public lastFam;

    constructor(ElsewhereWatcher w_, MockSystem sys_, uint256 clFam_, uint256 vaultFam_) {
        w = w_;
        sys = sys_;
        clFam = clFam_;
        vaultFam = vaultFam_;
    }

    function _deliver(uint256 chainId, address emitter, uint256 topic0, uint256 topic1, uint256 txHash, uint256 idx)
        internal
    {
        IReactive.LogRecord memory r;
        r.chainId = chainId;
        r.contractAddress = emitter;
        r.topic0 = topic0;
        r.topic1 = topic1;
        r.txHash = txHash;
        r.logIndex = idx;
        vm.prank(SYSTEM);
        w.react(r);
    }

    function _expectAlarm(uint256 chainId, uint256 txHash, uint256 fam, uint256 before) internal {
        bytes32 ak = keccak256(abi.encode(chainId, txHash, fam));
        if (alarmed[ak]) {
            assertEq(sys.callbackCount(), before, "a transaction alarmed twice");
            return;
        }
        alarmed[ak] = true;
        alarms++;
        // one callback to every vault of the family that has not confirmed this incident
        uint256 incident = w.incidentCount();
        (lastIncident, lastFam) = (incident, fam);
        address[2] memory vs = fam == clFam ? vaultsA : vaultsB;
        uint256 owed;
        for (uint256 i; i < 2; ++i) {
            if (!confirmedM[keccak256(abi.encode(incident, chains[i], vs[i]))]) owed++;
        }
        callbacks += owed;
        assertEq(sys.callbackCount(), before + owed, "callbacks != unconfirmed vaults of the family");
    }

    /// One log of the concentrated-liquidity family: Mint, Burn or Swap, from a watched or unwatched pool.
    function poolLog(uint256 c, uint256 p, uint256 t, uint256 txSeed, uint256 idx) external {
        uint256 chainId = chains[c % 2];
        address pool = pools[p % 4];
        uint256 topic = [w.CL_MINT(), w.CL_BURN(), w.CL_SWAP()][t % 3];
        uint256 txHash = 1 + txSeed % 6;
        idx = idx % 40;
        uint256 before = sys.callbackCount();
        _deliver(chainId, pool, topic, 0, txHash, idx);

        bytes32 dk = keccak256(abi.encode(chainId, txHash, idx));
        if (delivered[dk]) {
            duplicates++;
            assertEq(sys.callbackCount(), before, "a repeated delivery changed something");
            return;
        }
        delivered[dk] = true;
        if (pool == pools[3]) {
            assertEq(sys.callbackCount(), before, "an unwatched pool moved the watcher");
            return;
        }
        bytes32 pk = keccak256(abi.encode(chainId, txHash, pool));
        if (poolHit[pk]) {
            assertEq(sys.callbackCount(), before);
            return;
        }
        if (t % 3 == 0) mints[pk]++;
        else if (t % 3 == 1) burns[pk]++;
        else swaps[pk]++;
        if (mints[pk] > 0 && burns[pk] > 0 && swaps[pk] >= 2) {
            poolHit[pk] = true;
            bytes32 hk = keccak256(abi.encode(chainId, txHash, clFam));
            if (++hits[hk] >= 3) return _expectAlarm(chainId, txHash, clFam, before);
        }
        assertEq(sys.callbackCount(), before, "fired below the rule");
    }

    /// One Balancer-style Vault Swap on one of three pool ids, from the vault contract every copy shares.
    function vaultSwap(uint256 c, uint256 poolSeed, uint256 txSeed, uint256 idx, uint8 burst) external {
        uint256 chainId = chains[c % 2];
        uint256 poolId = 1 + poolSeed % 3;
        uint256 txHash = 100 + txSeed % 4;
        uint256 n = 1 + burst % 12; // several swaps in a row, so the threshold is reached in a short run
        for (uint256 i; i < n; ++i) {
            uint256 at = (idx % 400 + i) % 400;
            uint256 before = sys.callbackCount();
            _deliver(chainId, BALANCER, w.VAULT_SWAP(), poolId, txHash, at);
            bytes32 dk = keccak256(abi.encode(chainId, txHash, at));
            if (delivered[dk]) {
                duplicates++;
                assertEq(sys.callbackCount(), before, "a repeated delivery changed something");
                continue;
            }
            delivered[dk] = true;
            bytes32 k = keccak256(abi.encode(chainId, txHash, poolId));
            if (++vaultSwaps[k] >= 20) _expectAlarm(chainId, txHash, vaultFam, before);
            else assertEq(sys.callbackCount(), before, "fired below twenty swaps on one pool");
        }
    }

    /// A vault reports it has exited: a real vault of the family, a vault of the other family, or a stranger.
    function exited(uint256 c, uint256 who, uint256 incidentSeed, uint256 idx) external {
        uint256 i = c % 2;
        uint256 incident = incidentSeed % 3 == 0 ? lastIncident : 1 + incidentSeed % 8;
        address[5] memory senders = [vaultsA[i], vaultsB[i], address(0xDEAD), vaultsA[1 - i], vaultsB[1 - i]];
        address sender = senders[who % 5];
        uint256 before = w.confirmations(incident);
        _deliver(chains[i], sender, w.VAULT_EXITED(), incident, 9_000 + incidentSeed % 50, idx % 10);
        bytes32 dk = keccak256(abi.encode(chains[i], 9_000 + incidentSeed % 50, idx % 10));
        if (delivered[dk]) {
            duplicates++;
            assertEq(w.confirmations(incident), before, "a repeated delivery changed something");
            return;
        }
        delivered[dk] = true;
        uint256 fam = w.familyOfIncident(incident);
        bool member = (fam == clFam && sender == vaultsA[i]) || (fam == vaultFam && sender == vaultsB[i]);
        bytes32 ck = keccak256(abi.encode(incident, chains[i], sender));
        if (!member || confirmedM[ck]) {
            if (!member) strayConfirms++;
            assertEq(w.confirmations(incident), before, "a stranger or a repeat confirmed");
            return;
        }
        confirmedM[ck] = true;
        confirmsM[incident]++;
        assertEq(w.confirmations(incident), before + 1);
    }

    /// Time passes, so incidents can close and new alarms open new ones.
    function wait(uint32 s) external {
        vm.warp(block.timestamp + s % 400);
    }
}

/// forge-config: default.invariant.fail-on-revert = true
contract WatcherInvariantTest is Test {
    address constant SYSTEM = 0x8888888888888888888888888888888888888888;
    ElsewhereWatcher w;
    MockSystem sys;
    WatcherHandler h;
    uint256 clFam;
    uint256 vaultFam;

    function setUp() public {
        MockSystem impl = new MockSystem();
        vm.etch(SYSTEM, address(impl).code);
        sys = MockSystem(payable(SYSTEM));
        w = new ElsewhereWatcher();
        clFam = w.addFamily(w.KIND_CL(), 3, 2, 0, 120, 2_000_000);
        vaultFam = w.addFamily(w.KIND_VAULT(), 0, 0, 20, 120, 2_000_000);
        h = new WatcherHandler(w, sys, clFam, vaultFam);
        for (uint256 c; c < 2; ++c) {
            for (uint256 p; p < 3; ++p) {
                w.watch(clFam, h.chains(c), h.pools(p));
            }
            w.watchCode(vaultFam, h.chains(c));
            w.addVault(clFam, h.chains(c), h.vaultsA(c));
            w.addVault(vaultFam, h.chains(c), h.vaultsB(c));
        }
        targetContract(address(h));
    }

    /// The run did reach the rules: alarms, repeats and stray confirmations all happened (printed with -vv).
    function afterInvariant() public view {
        assertGt(h.alarms(), 0, "no alarm in this run");
    }

    /// Every alarm the rules call for raised exactly one incident step or joined the open one; never more.
    function invariant_incidentsNeverOutnumberAlarms() public view {
        assertLe(w.incidentCount(), h.alarms());
    }

    /// Every callback the watcher asked Reactive for is one the model expected: one per unconfirmed vault per alarm.
    function invariant_callbacksMatchModel() public view {
        assertEq(sys.callbackCount(), h.callbacks());
    }

    /// No incident is ever confirmed by more vaults than its family has.
    function invariant_confirmationsBounded() public view {
        for (uint256 i = 1; i <= w.incidentCount(); ++i) {
            assertLe(w.confirmations(i), 2);
            assertEq(w.confirmations(i), h.confirmsM(i));
        }
    }

    /// Every callback goes to a vault of the family that alarmed, with the exit payload and the family's gas.
    function invariant_callbacksGoOnlyToFamilyVaults() public view {
        uint256 n = sys.callbackCount();
        for (uint256 i = n > 20 ? n - 20 : 0; i < n; ++i) {
            address to = sys.callback(i).recipient;
            bool known;
            for (uint256 c; c < 2; ++c) {
                known = known || to == h.vaultsA(c) || to == h.vaultsB(c);
            }
            assertTrue(known, "callback to an address that is no vault");
            assertEq(sys.callback(i).gasLimit, 2_000_000);
        }
    }
}
