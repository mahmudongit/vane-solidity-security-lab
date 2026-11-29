// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @notice FIXED auction: pull payments (the withdrawal pattern).
///
/// A new bid no longer sends ETH to anyone. It only records what the previous bidder is owed.
/// Each user collects their own money with withdraw(). A bidder that cannot receive ETH can only
/// block their own withdrawal, never anyone else's bid.
contract SecureRefundAuction {
    address public immutable seller;
    uint256 public immutable endTime;

    address public highestBidder;
    uint256 public highestBid;
    bool public finalized;

    /// @notice Amounts owed to each address (outbid bidders and the seller).
    mapping(address => uint256) public pendingReturns;

    constructor(uint256 duration) {
        seller = msg.sender;
        endTime = block.timestamp + duration;
    }

    function bid() external payable {
        require(block.timestamp < endTime, "auction ended");
        require(msg.value > highestBid, "bid too low");

        // FIXED: credit the previous bidder instead of calling them.
        if (highestBidder != address(0)) {
            pendingReturns[highestBidder] += highestBid;
        }

        highestBidder = msg.sender;
        highestBid = msg.value;
    }

    function finalize() external {
        require(block.timestamp >= endTime, "not ended");
        require(!finalized, "already finalized");
        finalized = true;

        // FIXED: the seller also pulls their proceeds.
        pendingReturns[seller] += highestBid;
    }

    function withdraw() external {
        uint256 amount = pendingReturns[msg.sender];
        require(amount > 0, "nothing to withdraw");

        // Zero the balance BEFORE sending (checks-effects-interactions), so a reentrant call finds nothing.
        pendingReturns[msg.sender] = 0;

        (bool ok,) = msg.sender.call{value: amount}("");
        require(ok, "withdraw failed"); // reverts the zeroing too, so only this caller is affected
    }
}
