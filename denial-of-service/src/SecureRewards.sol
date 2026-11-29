// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @notice FIXED revenue-sharing contract: no loop, no push payments.
///
/// Revenue is recorded as a running "amount per holder" (accPerHolder). Each holder claims their own
/// share with claim(), which costs the same whether there are 10 holders or 10,000. A holder that cannot
/// receive ETH can only block their own claim.
contract SecureRewards {
    uint256 public constant PRECISION = 1e18;

    uint256 public holderCount;
    uint256 public accPerHolder; // cumulative revenue per holder, scaled by PRECISION

    mapping(address => bool) public isHolder;
    mapping(address => uint256) public rewardDebt; // accPerHolder value already accounted for, per holder

    function join() external {
        require(!isHolder[msg.sender], "already joined");
        isHolder[msg.sender] = true;
        holderCount += 1;

        // A new holder must not receive revenue that arrived before they joined.
        rewardDebt[msg.sender] = accPerHolder;
    }

    /// @notice Revenue arrives here. Lab simplification: revenue received while there are no holders stays unallocated.
    receive() external payable {
        if (holderCount > 0) {
            accPerHolder += (msg.value * PRECISION) / holderCount;
        }
    }

    function pending(address account) public view returns (uint256) {
        if (!isHolder[account]) return 0;
        return (accPerHolder - rewardDebt[account]) / PRECISION;
    }

    function claim() external {
        uint256 owed = pending(msg.sender);
        require(owed > 0, "nothing to claim");

        // Effects before interaction. Advance the debt by exactly what is paid, so the
        // fractional remainder keeps accruing instead of being lost.
        rewardDebt[msg.sender] += owed * PRECISION;

        (bool ok,) = msg.sender.call{value: owed}("");
        require(ok, "claim failed"); // reverts the debt update too: only this caller is affected
    }
}
