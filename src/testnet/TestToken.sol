// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title TestToken
/// @notice Test-network token for ELSEWHERE's demo pools. Anyone can take `drip` once per `cooldown` seconds so a
/// judge can deposit from their own wallet. Has no value.
contract TestToken is ERC20 {
    uint256 public immutable drip;
    uint256 public immutable cooldown;
    address public immutable minter;
    mapping(address => uint256) public lastDrip;

    error TooSoon(uint256 nextAt);
    error Unauthorized();

    constructor(string memory name_, string memory symbol_, uint256 drip_, uint256 cooldown_) ERC20(name_, symbol_) {
        drip = drip_;
        cooldown = cooldown_;
        minter = msg.sender;
    }

    function faucet() external {
        uint256 next = lastDrip[msg.sender] + cooldown;
        if (lastDrip[msg.sender] != 0 && block.timestamp < next) revert TooSoon(next);
        lastDrip[msg.sender] = block.timestamp;
        _mint(msg.sender, drip);
    }

    /// @notice Deployer-only mint for seeding demo pools and the latency runs.
    function mint(address to, uint256 amount) external {
        if (msg.sender != minter) revert Unauthorized();
        _mint(to, amount);
    }
}
