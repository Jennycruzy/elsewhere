// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console } from "forge-std/Script.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { ElsewhereGuard } from "../src/ElsewhereGuard.sol";
import { TestToken } from "../src/testnet/TestToken.sol";
import { INonfungiblePositionManager, IUniswapV3Pool } from "../src/interfaces/IUniswapV3.sol";

interface IApproveAll {
    function setApprovalForAll(address operator, bool approved) external;
    function isApprovedForAll(address owner, address operator) external view returns (bool);
}

/// @notice What a liquidity provider does once to be guarded, on this test network: take the test tokens from their
/// faucets, mint their own positions in the first two family-1 pools (the pools the public drain hits), approve the
/// guard on the position manager and register each position. The positions stay in the holder's wallet.
/// Run again later to top the same positions back up after an exit (POSITION_IDS="id1,id2"): no new step to be
/// guarded again.
///   HOLDER_KEY=... forge script script/GuardHolder.s.sol --rpc-url <net> --broadcast --slow
/// Optional: AMOUNT (each token per position, default 100 ether), POSITION_IDS.
contract GuardHolder is Script {
    function run() external {
        string memory json = vm.readFile(
            string.concat(vm.projectRoot(), "/deployments/", vm.toString(block.chainid), ".json")
        );
        address[] memory pools = vm.parseJsonAddressArray(json, ".pools");
        INonfungiblePositionManager npm = INonfungiblePositionManager(vm.parseJsonAddress(json, ".npm"));
        ElsewhereGuard guard = ElsewhereGuard(payable(vm.parseJsonAddress(json, ".guard")));
        uint256 amount = vm.envOr("AMOUNT", uint256(100 ether));
        uint256[] memory ids = vm.envOr("POSITION_IDS", ",", new uint256[](0));
        uint256 pk = vm.envUint("HOLDER_KEY");
        address holder = vm.addr(pk);

        vm.startBroadcast(pk);
        for (uint256 i; i < 2; ++i) {
            IUniswapV3Pool pool = IUniswapV3Pool(pools[i]);
            address[2] memory toks = [pool.token0(), pool.token1()];
            for (uint256 t; t < 2; ++t) {
                if (IERC20(toks[t]).balanceOf(holder) < amount) TestToken(toks[t]).faucet();
                if (IERC20(toks[t]).allowance(holder, address(npm)) < amount) {
                    IERC20(toks[t]).approve(address(npm), type(uint256).max);
                }
            }
            if (ids.length > 0) {
                npm.increaseLiquidity(
                    INonfungiblePositionManager.IncreaseLiquidityParams({
                        tokenId: ids[i], amount0Desired: amount, amount1Desired: amount, amount0Min: 0,
                        amount1Min: 0, deadline: block.timestamp + 600
                    })
                );
                console.log("topped up", ids[i]);
                continue;
            }
            int24 s = pool.tickSpacing();
            (uint256 id,,,) = npm.mint(
                INonfungiblePositionManager.MintParams({
                    token0: toks[0],
                    token1: toks[1],
                    fee: pool.fee(),
                    tickLower: -100 * s,
                    tickUpper: 100 * s,
                    amount0Desired: amount,
                    amount1Desired: amount,
                    amount0Min: 0,
                    amount1Min: 0,
                    recipient: holder,
                    deadline: block.timestamp + 600
                })
            );
            if (!IApproveAll(address(npm)).isApprovedForAll(holder, address(guard))) {
                IApproveAll(address(npm)).setApprovalForAll(address(guard), true);
            }
            guard.guard(id);
            console.log("guarded position", id);
        }
        vm.stopBroadcast();
    }
}
