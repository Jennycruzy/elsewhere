// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { IUniswapV3Pool } from "../interfaces/IUniswapV3.sol";
import { PatternAttacker } from "./PatternAttacker.sol";

interface IFaucetToken {
    function faucet() external;
}

/// @title PublicDrain
/// @notice Test-network only. The same drain pattern as PatternAttacker, which anyone can fire, so a visitor can
/// set ELSEWHERE off from their own wallet and watch the exits land. The pools and sizes are fixed at deployment,
/// a caller chooses nothing, and one drain is allowed per `cooldown` seconds for everyone together, because every
/// drain costs the watcher Reactive gas. It tops up its own test tokens from their public faucets.
contract PublicDrain is PatternAttacker {
    uint256 public constant AMOUNT = 10 ether;
    uint256 public constant SWAP = 1 ether;

    address[] internal _pools;
    IFaucetToken public immutable tokenA;
    IFaucetToken public immutable tokenB;
    uint256 public immutable cooldown;
    uint256 public lastDrain;

    event Drained(address indexed by, uint256 indexed run, uint256 nextAt);

    error TooSoon(uint256 nextAt);

    constructor(address npm_, address[] memory pools_, address tokenA_, address tokenB_, uint256 cooldown_)
        PatternAttacker(npm_)
    {
        _pools = pools_;
        tokenA = IFaucetToken(tokenA_);
        tokenB = IFaucetToken(tokenB_);
        cooldown = cooldown_;
    }

    function pools() external view returns (address[] memory) {
        return _pools;
    }

    /// @notice When the next drain may be fired (0 = now).
    function nextAt() public view returns (uint256) {
        if (lastDrain == 0) return 0;
        uint256 n = lastDrain + cooldown;
        return block.timestamp >= n ? 0 : n;
    }

    /// @notice Fire the drain pattern on the watched pools, in one transaction.
    function drain() external {
        uint256 n = nextAt();
        if (n != 0) revert TooSoon(n);
        lastDrain = block.timestamp;
        _topUp(tokenA);
        _topUp(tokenB);
        for (uint256 i; i < _pools.length; ++i) {
            _hit(IUniswapV3Pool(_pools[i]), AMOUNT, SWAP);
        }
        emit PatternRun(++runs, _pools.length, block.timestamp);
        emit Drained(msg.sender, runs, block.timestamp + cooldown);
    }

    /// @dev Each pool takes at most AMOUNT + SWAP of a token at a time and hands most of it back, so a few times that
    /// is plenty; the faucet has its own cooldown, so a failed top-up is ignored.
    function _topUp(IFaucetToken t) internal {
        if (IERC20(address(t)).balanceOf(address(this)) < 4 * (AMOUNT + SWAP)) {
            try t.faucet() { } catch { }
        }
    }
}
