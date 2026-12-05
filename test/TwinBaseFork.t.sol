// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { ElsewhereBalancerVault } from "../src/ElsewhereBalancerVault.sol";
import { IBalancerVault } from "../src/interfaces/IBalancerV2.sol";

/// @notice Two depositors, one real attack.
///
/// Base mainnet is forked at the end of block 37683373, just before the attacker's first Balancer transaction on
/// Base (3 Nov 2025, 07:48:15 UTC, block 37683374, 88 s after the watcher's rule first fires on Ethereum). Two depositors
/// join the three Base pools the attacker drained with the same WETH, through Balancer's own `joinPool`. One puts
/// the BPT in ElsewhereBalancerVault, the other just holds it. The vault's exit arrives through Base's real Reactive
/// callback proxy, exactly as the watcher sends it. Then every Balancer drain transaction on Base from 07:48:15 to
/// 07:48:21 (the attacker's and the copycats') is executed again from its own hash with `vm.transact`. Afterwards
/// both depositors take out everything they can.
///
/// `test_replay_matchesTheChain` first shows the replay is faithful: with no twins added, the three pools end with
/// exactly the balances Base itself recorded after the drain.
///
/// Timing: the vault exits here at the fork point. On the day the alarm came 88 s before the Base drain and the
/// live loop on Reactive delivers an exit in about 2 s, so the real exit would have landed about 85 s before the
/// attacker reached Base. The pools' ordinary trading in those 85 s is not replayed.
contract TwinBaseForkTest is Test {
    IBalancerVault constant BAL = IBalancerVault(0xBA12222222228d8Ba445958a75a0704d566BF2C8);
    address constant PROXY = 0xCc780DdE33f56f55dE778D42c930959374a4a068; // Reactive callback proxy, Base mainnet
    address constant WATCHER = address(0x5EE);
    address constant WETH = 0x4200000000000000000000000000000000000006;
    uint256 constant JOIN_EXACT_TOKENS_IN = 1; // composable stable pools
    uint256 constant EXIT_EXACT_BPT_IN_ALL_TOKENS = 2; // composable stable pools, proportional

    bytes32 constant FIRST_DRAIN = 0x29135f912d67db38478d0be70b9f2a1fab3b121b74d776f835ac66d6df134ec5;
    /// @dev The end of the block before the first drain. (Forking at the drain transaction itself would re-execute
    /// the 62 transactions before it in its block over RPC; `test_replay_matchesTheChain` shows none of them
    /// matters for these pools.)
    uint256 constant FORK_BLOCK = 37683373;

    bytes32[3] POOLS = [
        bytes32(0xc771c1a5905420daec317b154eb13e4198ba97d0000000000000000000000023), // rETH/WETH
        bytes32(0xab99a3e856deb448ed99713dfce62f937e2d4d74000000000000000000000118), // weETH/WETH
        bytes32(0xfb4c2e6e6e27b5b4a07a36360c89ede29bb3c9b6000000000000000000000026) // cbETH/WETH
    ];

    bytes32[] drains;
    ElsewhereBalancerVault vault;
    address protectedLp = makeAddr("protected");
    address plainLp = makeAddr("plain");

    function setUp() public {
        vm.createSelectFork(vm.rpcUrl("base_archive"), FORK_BLOCK);
        // every Balancer drain on Base from 07:48:15 to 07:48:21 UTC, in chain order (blocks 37683374-37683377):
        // the attacker 0x506d1f9e (3), then copycats 0x2a49c6fd, 0x8bfe825b, 0xeb179b01
        drains.push(0x29135f912d67db38478d0be70b9f2a1fab3b121b74d776f835ac66d6df134ec5);
        drains.push(0x8c6c50e7c08933a82866ca6e2b750e125628b322ff4f4d666712998c8bf99c27);
        drains.push(0x438eb9e7cdb8c0e38e4a712f45b6af46593bc200ece890df02ffabf27ba80019);
        drains.push(0xc02e6cc0a25a64fb17bb42205c566353e870ed1bb670a78bf90be709d281d32d);
        drains.push(0xe9245fb124c3a6ff6a0e39c6d0db02b74b3a3d805f6bf016f4b9ac56cbfb73ae);
        drains.push(0x927c9e6d9fc26b2ee13b88f553701a4e7514f8220d34e6517c634ddd135cd874);
        drains.push(0xd61f26bd435b31f781165a522fc78a040f864eafc74e07f86314ca265d96287d);
        drains.push(0x903335260e7da6d3dd46d0aa6c9c796f582134b79ca637d3597e8c692709191f);
        drains.push(0x21a1e9663ac0049a2fa198cc65cfa1c3f1de438801510cb5d6e601d23984d0c8);
        drains.push(0x545b8c9b6154ca76b42303b5241c71948c6b0aff9a94f9b68f8b5a353459fd11);
        drains.push(0x9cb7f6b06578f120d4d3b957aa14db07919224b65a96e44785b7e07d408daaee);
        drains.push(0xcd533b04c63236335a1157d9e260d2fe45da84fcb0aef2accb5e6c334534f04e);
        drains.push(0x5ee0ac40b58ac0ae2f4404a0afb6edce8a814b9dda829c06388209fe2369d649);

        vault = new ElsewhereBalancerVault(PROXY, WATCHER, address(BAL), 0);
        for (uint256 i; i < 3; ++i) {
            vault.listPool(POOLS[i], 1, uint8(EXIT_EXACT_BPT_IN_ALL_TOKENS));
        }
    }

    // ------------------------------------------------------------------ the replay is the real attack

    /// @dev Pool balances Base recorded at the end of block 37683377, after the last of these drains. Ordinary
    /// transactions in the same blocks are not replayed, so the match is to 0.01% of what each pool held
    /// before the drain, not to the wei.
    function test_replay_matchesTheChain() public {
        uint256[2][3] memory start;
        for (uint256 i; i < 3; ++i) {
            (, uint256[] memory b,) = BAL.getPoolTokens(POOLS[i]);
            start[i] = [b[0], b[1]];
        }
        for (uint256 d; d < drains.length; ++d) {
            vm.transact(drains[d]);
        }
        _assertBalances(0, start[0], [uint256(91744892513810), 80155057469559]); // WETH, rETH
        _assertBalances(1, start[1], [uint256(403140), 2392216726283]); // weETH, WETH
        _assertBalances(2, start[2], [uint256(23065), 3354549593236]); // cbETH, WETH
    }

    function _assertBalances(uint256 i, uint256[2] memory start, uint256[2] memory onChain) internal {
        (, uint256[] memory bal,) = BAL.getPoolTokens(POOLS[i]);
        for (uint256 k; k < 2; ++k) {
            emit log_named_uint(string.concat("pool ", vm.toString(i), " token ", vm.toString(k), " before"), start[k]);
            emit log_named_uint("  after, replay", bal[k]);
            emit log_named_uint("  after, on chain", onChain[k]);
            assertApproxEqAbs(bal[k], onChain[k], start[k] / 1e4, "drained as on chain, to 0.01% of the pool");
            assertLt(bal[k], start[k] / 1e4, "pool emptied: under 0.01% left");
        }
    }

    // ------------------------------------------------------------------ two depositors

    function test_twin_realBaseDrain() public {
        // each twin joins each pool with 1% of the WETH the pool held at that moment
        uint256[3] memory wethIn;
        for (uint256 i; i < 3; ++i) {
            wethIn[i] = _poolWeth(i) / 100;
            uint256 a = _join(protectedLp, i, wethIn[i]);
            uint256 b = _join(plainLp, i, wethIn[i]);
            assertApproxEqRel(a, b, 1e15, "same position, to 0.1%");
            emit log_named_uint("BPT, vault depositor", a);
            emit log_named_uint("BPT, plain depositor", b);
            vm.startPrank(protectedLp);
            IERC20(_bpt(i)).approve(address(vault), a);
            vault.deposit(POOLS[i], a);
            vm.stopPrank();
        }

        // what the plain twin could take out right now, before anything happens
        uint256 snap = vm.snapshotState();
        string memory before_ = _exitRecord("before", plainLp);
        vm.revertToState(snap);

        // ELSEWHERE: the watcher's exit callback, through Base's Reactive callback proxy
        vm.prank(PROXY);
        vault.exit(WATCHER, 1, 1, 8453, uint256(FIRST_DRAIN));
        for (uint256 i; i < 3; ++i) {
            assertTrue(vault.pool(POOLS[i]).out, "vault pulled the pool");
        }

        // the real attack and the copycats, from their own transactions
        for (uint256 d; d < drains.length; ++d) {
            vm.transact(drains[d]);
        }

        // after: the protected depositor withdraws from the vault; the plain one exits the pool
        string memory protected_ = _withdrawRecord("protected", protectedLp);
        string memory plain_ = _exitRecord("plain", plainLp);

        string memory o = "twin";
        vm.serializeUint(o, "wethIn", _arr(wethIn));
        vm.serializeBytes32(o, "firstDrain", FIRST_DRAIN);
        vm.serializeString(o, "before", before_);
        vm.serializeString(o, "protected", protected_);
        string memory json = vm.serializeString(o, "plain", plain_);
        vm.writeJson(json, "./site/data/twin/base-raw.json");
    }

    // ------------------------------------------------------------------ helpers

    function _bpt(uint256 i) internal view returns (address a) {
        (a,) = BAL.getPool(POOLS[i]);
    }

    function _poolWeth(uint256 i) internal view returns (uint256) {
        (address[] memory tokens, uint256[] memory bal,) = BAL.getPoolTokens(POOLS[i]);
        for (uint256 k; k < tokens.length; ++k) {
            if (tokens[k] == WETH) return bal[k];
        }
        revert("no WETH");
    }

    /// @dev Join pool i with WETH only, the way a depositor does. Composable stable pools list their own BPT
    /// among the assets, and the join's amounts leave it out.
    function _join(address who, uint256 i, uint256 wethIn) internal returns (uint256 bpt) {
        (address[] memory tokens,,) = BAL.getPoolTokens(POOLS[i]);
        address b = _bpt(i);
        uint256[] memory maxIn = new uint256[](tokens.length);
        uint256[] memory userAmounts = new uint256[](tokens.length - 1);
        uint256 j;
        for (uint256 k; k < tokens.length; ++k) {
            if (tokens[k] == b) continue;
            if (tokens[k] == WETH) {
                maxIn[k] = wethIn;
                userAmounts[j] = wethIn;
            }
            ++j;
        }
        deal(WETH, who, IERC20(WETH).balanceOf(who) + wethIn);
        uint256 before = IERC20(b).balanceOf(who);
        vm.startPrank(who);
        IERC20(WETH).approve(address(BAL), wethIn);
        BAL.joinPool(
            POOLS[i],
            who,
            who,
            IBalancerVault.JoinPoolRequest({
                assets: tokens,
                maxAmountsIn: maxIn,
                userData: abi.encode(JOIN_EXACT_TOKENS_IN, userAmounts, uint256(0)),
                fromInternalBalance: false
            })
        );
        vm.stopPrank();
        bpt = IERC20(b).balanceOf(who) - before;
    }

    /// @dev Proportional exit of all of `who`'s BPT of each pool; records what came out per pool token.
    function _exitRecord(string memory key, address who) internal returns (string memory json) {
        for (uint256 i; i < 3; ++i) {
            (address[] memory tokens,,) = BAL.getPoolTokens(POOLS[i]);
            uint256[] memory before = _balances(tokens, who);
            uint256 bpt = IERC20(_bpt(i)).balanceOf(who);
            bool ok;
            vm.prank(who);
            try BAL.exitPool(
                POOLS[i],
                who,
                payable(who),
                IBalancerVault.ExitPoolRequest({
                    assets: tokens,
                    minAmountsOut: new uint256[](tokens.length),
                    userData: abi.encode(EXIT_EXACT_BPT_IN_ALL_TOKENS, bpt),
                    toInternalBalance: false
                })
            ) {
                ok = true;
            } catch { }
            json = _row(key, i, tokens, _delta(tokens, who, before, _bpt(i)), ok);
        }
    }

    /// @dev Withdraw all of `who`'s vault shares of each pool; records what came out per pool token.
    function _withdrawRecord(string memory key, address who) internal returns (string memory json) {
        for (uint256 i; i < 3; ++i) {
            (address[] memory tokens,,) = BAL.getPoolTokens(POOLS[i]);
            uint256[] memory before = _balances(tokens, who);
            uint256 s = vault.shares(POOLS[i], who);
            vm.prank(who);
            vault.withdraw(POOLS[i], s);
            json = _row(key, i, tokens, _delta(tokens, who, before, _bpt(i)), true);
        }
    }

    function _balances(address[] memory tokens, address who) internal view returns (uint256[] memory b) {
        b = new uint256[](tokens.length);
        for (uint256 k; k < tokens.length; ++k) {
            b[k] = IERC20(tokens[k]).balanceOf(who);
        }
    }

    function _delta(address[] memory tokens, address who, uint256[] memory before, address bpt)
        internal
        view
        returns (uint256[] memory d)
    {
        d = new uint256[](tokens.length);
        for (uint256 k; k < tokens.length; ++k) {
            if (tokens[k] == bpt) continue;
            d[k] = IERC20(tokens[k]).balanceOf(who) - before[k];
        }
    }

    function _row(string memory key, uint256 i, address[] memory tokens, uint256[] memory got, bool ok)
        internal
        returns (string memory)
    {
        string memory k = string.concat(key, vm.toString(i));
        vm.serializeBytes32(k, "poolId", POOLS[i]);
        vm.serializeBool(k, "exitSucceeded", ok);
        vm.serializeAddress(k, "tokens", tokens);
        string memory row = vm.serializeUint(k, "amounts", got);
        return vm.serializeString(key, vm.toString(i), row);
    }

    function _arr(uint256[3] memory a) internal pure returns (uint256[] memory r) {
        r = new uint256[](3);
        for (uint256 i; i < 3; ++i) {
            r[i] = a[i];
        }
    }
}
