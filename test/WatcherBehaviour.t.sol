// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";
import { ElsewhereWatcher } from "../src/ElsewhereWatcher.sol";
import { MockSystem } from "./helpers/MockSystem.sol";

contract WatcherBehaviourTest is Test {
    address constant SYSTEM = 0x8888888888888888888888888888888888888888;
    uint256 constant A = 84532; // Base Sepolia
    uint256 constant B = 1301; // Unichain Sepolia

    ElsewhereWatcher watcher;
    MockSystem sys;
    uint256 fam;

    address constant P1 = address(0x1001);
    address constant P2 = address(0x1002);
    address constant P3 = address(0x1003);
    address constant VAULT_A = address(0xAAA1);
    address constant VAULT_B = address(0xBBB1);

    uint256 txSeq = 1;
    uint256 logSeq;

    function setUp() public {
        MockSystem impl = new MockSystem();
        vm.etch(SYSTEM, address(impl).code);
        sys = MockSystem(payable(SYSTEM));
        watcher = new ElsewhereWatcher();
        fam = watcher.addFamily(watcher.KIND_CL(), 3, 2, 0, 60, 2_000_000);
        watcher.watch(fam, A, P1);
        watcher.watch(fam, A, P2);
        watcher.watch(fam, A, P3);
        watcher.watch(fam, B, P1);
        watcher.watch(fam, B, P2);
        watcher.watch(fam, B, P3);
        watcher.addVault(fam, A, VAULT_A);
        watcher.addVault(fam, B, VAULT_B);
    }

    function _send(uint256 chainId, address emitter, uint256 topic0, uint256 topic1, uint256 txHash) internal {
        IReactive.LogRecord memory r;
        r.chainId = chainId;
        r.contractAddress = emitter;
        r.topic0 = topic0;
        r.topic1 = topic1;
        r.txHash = txHash;
        r.logIndex = ++logSeq;
        vm.prank(SYSTEM);
        watcher.react(r);
    }

    /// @dev One tx in which `pools` pools each show mint, two swaps, burn.
    function _attack(uint256 chainId, uint256 pools) internal returns (uint256 txHash) {
        txHash = uint256(keccak256(abi.encode("tx", txSeq++)));
        address[3] memory ps = [P1, P2, P3];
        for (uint256 i; i < pools; ++i) {
            _send(chainId, ps[i], watcher.CL_MINT(), 0, txHash);
            _send(chainId, ps[i], watcher.CL_SWAP(), 0, txHash);
            _send(chainId, ps[i], watcher.CL_SWAP(), 0, txHash);
            _send(chainId, ps[i], watcher.CL_BURN(), 0, txHash);
        }
    }

    function _exited(uint256 chainId, address vault, uint256 incident) internal {
        _send(chainId, vault, watcher.VAULT_EXITED(), incident, uint256(keccak256(abi.encode("exit", logSeq))));
    }

    // ------------------------------------------------------------------ setup

    function test_subscriptions_perPoolAndPerVault() public view {
        // 6 pools x (Swap, Mint, Burn) + 2 vaults x Exited
        assertEq(sys.subCount(), 6 * 3 + 2);
    }

    function test_setup_isOwnerOnly() public {
        vm.startPrank(address(0xBAD));
        vm.expectRevert(ElsewhereWatcher.Unauthorized.selector);
        watcher.watch(fam, A, address(0x9));
        vm.expectRevert(ElsewhereWatcher.Unauthorized.selector);
        watcher.addVault(fam, A, address(0x9));
        vm.expectRevert(ElsewhereWatcher.Unauthorized.selector);
        watcher.setPaused(true);
        vm.expectRevert(ElsewhereWatcher.Unauthorized.selector);
        watcher.addFamily(1, 3, 2, 0, 60, 2_000_000);
        vm.stopPrank();
    }

    function test_setup_rejectsBadParams() public {
        vm.expectRevert(ElsewhereWatcher.InvalidParams.selector);
        watcher.addFamily(1, 0, 2, 0, 60, 2_000_000);
        vm.expectRevert(ElsewhereWatcher.InvalidParams.selector);
        watcher.addFamily(1, 3, 2, 0, 60, 99_999);
        vm.expectRevert(ElsewhereWatcher.InvalidParams.selector);
        watcher.addFamily(2, 0, 0, 0, 60, 2_000_000);
        vm.expectRevert(ElsewhereWatcher.InvalidParams.selector);
        watcher.addFamily(9, 3, 2, 20, 60, 2_000_000);
        vm.expectRevert(ElsewhereWatcher.AlreadyWatched.selector);
        watcher.watch(fam, A, P1);
    }

    // ------------------------------------------------------------------ alarms

    function test_twoPools_doNotFire_threeDo() public {
        _attack(A, 2);
        assertEq(watcher.incidentCount(), 0);
        assertEq(sys.callbackCount(), 0);
        _attack(A, 3);
        assertEq(watcher.incidentCount(), 1);
        assertEq(sys.callbackCount(), 2);
    }

    function test_patternSplitAcrossTxs_doesNotFire() public {
        // Mint in one tx, swaps in another, burn in a third: normal LP life, never one tx.
        address[3] memory ps = [P1, P2, P3];
        for (uint256 i; i < 3; ++i) {
            _send(A, ps[i], watcher.CL_MINT(), 0, 101);
            _send(A, ps[i], watcher.CL_SWAP(), 0, 102);
            _send(A, ps[i], watcher.CL_SWAP(), 0, 102);
            _send(A, ps[i], watcher.CL_BURN(), 0, 103);
        }
        assertEq(watcher.incidentCount(), 0);
    }

    function test_callbacks_goToEveryVault_withOriginDetails() public {
        uint256 txHash = _attack(A, 3);
        assertEq(sys.callbackCount(), 2);
        ISystemContract.CallbackConfiguration_V_1_0 memory c0 = sys.callback(0);
        ISystemContract.CallbackConfiguration_V_1_0 memory c1 = sys.callback(1);
        assertEq(c0.chainId, A);
        assertEq(c0.recipient, VAULT_A);
        assertEq(c1.chainId, B);
        assertEq(c1.recipient, VAULT_B);
        assertEq(c1.gasLimit, 2_000_000);
        assertEq(
            c1.payload,
            abi.encodeWithSignature(
                "exit(address,uint256,uint256,uint256,uint256)", address(0), uint256(1), fam, A, txHash
            )
        );
    }

    function test_sameTx_neverAlarmsTwice() public {
        uint256 txHash = _attack(A, 3);
        // More logs of the same tx keep arriving (the real attack tx had hundreds).
        _send(A, P1, watcher.CL_SWAP(), 0, txHash);
        _send(A, P2, watcher.CL_MINT(), 0, txHash);
        assertEq(sys.callbackCount(), 2);
    }

    function test_cooldown_joinsOpenIncident_thenOpensNewOne() public {
        _attack(A, 3);
        _attack(B, 3); // the attacker reaches the second chain 62 s later
        assertEq(watcher.incidentCount(), 1, "inside the cooldown both alarms are one incident");
        assertEq(sys.callbackCount(), 4, "unconfirmed vaults are asked again");
        vm.warp(block.timestamp + 61);
        _attack(A, 3);
        assertEq(watcher.incidentCount(), 2);
    }

    function test_confirmedVaults_areNotAskedAgain() public {
        _attack(A, 3);
        _exited(B, VAULT_B, 1);
        assertTrue(watcher.confirmed(keccak256(abi.encode(uint256(1), B, VAULT_B))));
        _attack(B, 3);
        // Only vault A is still unconfirmed.
        assertEq(sys.callbackCount(), 3);
        assertEq(sys.callback(2).recipient, VAULT_A);
    }

    function test_contained_whenEveryVaultConfirms() public {
        _attack(A, 3);
        _exited(A, VAULT_A, 1);
        vm.expectEmit(true, true, false, false, address(watcher));
        emit ElsewhereWatcher.Contained(1, fam);
        _exited(B, VAULT_B, 1);
        assertEq(watcher.confirmations(1), 2);
    }

    function test_exitedFromUnknownVault_orWrongIncident_isIgnored() public {
        _attack(A, 3);
        _exited(B, address(0xDEAD), 1);
        _exited(B, VAULT_B, 7);
        assertEq(watcher.confirmations(1), 0);
        // and a repeated confirmation counts once
        _exited(B, VAULT_B, 1);
        _exited(B, VAULT_B, 1);
        assertEq(watcher.confirmations(1), 1);
    }

    /// @notice One vault can serve several families: it is subscribed once, and its confirmations count only for
    /// the incident's own family.
    function test_oneVault_inTwoFamilies() public {
        uint256 t = watcher.addTripwireFamily(uint256(keccak256("Tripped()")), 1, 60, 2_000_000);
        uint256 subs = sys.subCount();
        watcher.addVault(t, B, VAULT_B);
        assertEq(sys.subCount(), subs, "Exited already subscribed for this vault");
        assertTrue(watcher.isVault(t, B, VAULT_B));
        assertTrue(watcher.isVault(fam, B, VAULT_B));
        assertFalse(watcher.isVault(t, A, VAULT_A));
        vm.expectRevert(ElsewhereWatcher.AlreadyWatched.selector);
        watcher.addVault(t, B, VAULT_B);

        watcher.watch(t, A, address(0x7E1));
        _send(A, address(0x7E1), uint256(keccak256("Tripped()")), 0, uint256(keccak256("trip")));
        assertEq(watcher.familyOfIncident(1), t);
        assertEq(sys.callbackCount(), 1, "only the tripwire family's vault");
        assertEq(sys.callback(0).recipient, VAULT_B);
        _exited(A, VAULT_A, 1); // vault A is not in the tripwire family
        assertEq(watcher.confirmations(1), 0);
        _exited(B, VAULT_B, 1);
        assertEq(watcher.confirmations(1), 1);
    }

    function test_paused_alarmsButSendsNothing() public {
        watcher.setPaused(true);
        _attack(A, 3);
        assertEq(watcher.incidentCount(), 1);
        assertEq(sys.callbackCount(), 0);
    }

    function test_balancerShape_firesAtTwentySwapsOnOnePool() public {
        uint256 vf = watcher.addFamily(watcher.KIND_VAULT(), 0, 0, 20, 60, 2_000_000);
        address bv = address(0xBA12);
        watcher.watch(vf, A, bv);
        watcher.addVault(vf, B, address(0xBBB2));
        uint256 pool1 = uint256(keccak256("pool1"));
        uint256 pool2 = uint256(keccak256("pool2"));
        for (uint256 i; i < 19; ++i) {
            _send(A, bv, watcher.VAULT_SWAP(), pool1, 555);
            _send(A, bv, watcher.VAULT_SWAP(), pool2, 555);
        }
        assertEq(sys.callbackCount(), 0, "19 + 19 across two pools is not 20 on one");
        _send(A, bv, watcher.VAULT_SWAP(), pool1, 555);
        assertEq(sys.callbackCount(), 1);
    }
}
