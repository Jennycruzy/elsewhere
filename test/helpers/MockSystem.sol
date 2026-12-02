// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";

/// @dev Stand-in for the Reactive system contract at 0x8888…8888 in unit tests: records subscriptions and callback
/// requests so tests can assert on them. End-to-end delivery is covered by the Reactive test kit elsewhere.
contract MockSystem {
    struct Sub {
        uint256 chainId;
        address emitter;
        uint256 topic0;
    }

    Sub[] public subs;
    ISystemContract.CallbackConfiguration_V_1_0[] internal _callbacks;

    function subscribe(uint256 chainId, address emitter, uint256 topic0, uint256, uint256, uint256) external {
        subs.push(Sub(chainId, emitter, topic0));
    }

    function unsubscribe(uint256, address, uint256, uint256, uint256, uint256) external { }

    function requestCallbackV_1_0(ISystemContract.CallbackConfiguration_V_1_0 memory config) external {
        _callbacks.push(config);
    }

    function debt(address) external pure returns (uint256) {
        return 0;
    }

    function subCount() external view returns (uint256) {
        return subs.length;
    }

    function callbackCount() external view returns (uint256) {
        return _callbacks.length;
    }

    function callback(uint256 i) external view returns (ISystemContract.CallbackConfiguration_V_1_0 memory) {
        return _callbacks[i];
    }

    receive() external payable { }
}
