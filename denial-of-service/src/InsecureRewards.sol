// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @notice VULNERABLE revenue-sharing contract. Anyone can join; distribute() pays every holder in one loop.
///
/// Two ways to freeze it:
///   1. Unbounded loop: the cost of distribute() grows with the number of holders. Anyone can join,
///      so an attacker can add enough addresses that distribute() no longer fits in a block.
///   2. All-or-nothing payment: one holder that rejects ETH makes require(ok) revert the whole loop.
contract InsecureRewards {
    address[] public holders;
    mapping(address => bool) public isHolder;

    function join() external {
        require(!isHolder[msg.sender], "already joined");
        isHolder[msg.sender] = true;
        holders.push(msg.sender);
    }

    function holderCount() external view returns (uint256) {
        return holders.length;
    }

    /// @notice Revenue arrives here.
    receive() external payable {}

    function distribute() external {
        uint256 n = holders.length;
        require(n > 0, "no holders");

        uint256 share = address(this).balance / n;

        // VULNERABLE: unbounded loop over a user-controlled array
        for (uint256 i = 0; i < n; i++) {
            (bool ok,) = holders[i].call{value: share}("");
            // VULNERABLE: one failing holder reverts the payments to everyone
            require(ok, "payment failed");
        }
    }
}
