// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @notice VULNERABLE auction. Each new bid immediately refunds the previous highest bidder (push payment).
///
/// The refund is an external call that must succeed. If the previous bidder is a contract whose
/// receive() reverts, every later bid reverts too: the auction is frozen on that bidder's price.
contract InsecureRefundAuction {
    address public immutable seller;
    uint256 public immutable endTime;

    address public highestBidder;
    uint256 public highestBid;
    bool public finalized;

    constructor(uint256 duration) {
        seller = msg.sender;
        endTime = block.timestamp + duration;
    }

    function bid() external payable {
        require(block.timestamp < endTime, "auction ended");
        require(msg.value > highestBid, "bid too low");

        address previousBidder = highestBidder;
        uint256 previousBid = highestBid;

        highestBidder = msg.sender;
        highestBid = msg.value;

        if (previousBidder != address(0)) {
            // VULNERABLE: the whole bid depends on this external call succeeding.
            // The previous bidder decides whether it succeeds, not the new bidder or the seller.
            (bool ok,) = previousBidder.call{value: previousBid}("");
            require(ok, "refund failed");
        }
    }

    function finalize() external {
        require(block.timestamp >= endTime, "not ended");
        require(!finalized, "already finalized");
        finalized = true;

        (bool ok,) = seller.call{value: highestBid}("");
        require(ok, "payout failed");
    }
}
