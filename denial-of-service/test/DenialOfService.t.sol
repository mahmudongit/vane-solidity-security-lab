// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import {InsecureRefundAuction} from "../src/InsecureRefundAuction.sol";
import {SecureRefundAuction} from "../src/SecureRefundAuction.sol";
import {InsecureRewards} from "../src/InsecureRewards.sol";
import {SecureRewards} from "../src/SecureRewards.sol";
import {RevertingBidder, RevertingHolder, IJoinable} from "../src/DoSAttackers.sol";

contract DenialOfServiceTest is Test {
    InsecureRefundAuction public insecureAuction;
    SecureRefundAuction public secureAuction;
    InsecureRewards public insecureRewards;
    SecureRewards public secureRewards;

    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address carol = makeAddr("carol");

    uint256 constant AUCTION_DURATION = 1 days;

    // Illustrative block gas limit used to show the loop no longer fits in a block.
    // Check the current limit of the chain you care about.
    uint256 constant BLOCK_GAS_LIMIT = 30_000_000;
    uint256 constant BLOAT_HOLDERS = 6_000;

    /// @dev This test contract deploys the auctions, so it is the seller and must be able to receive ETH.
    receive() external payable {}

    function setUp() public {
        insecureAuction = new InsecureRefundAuction(AUCTION_DURATION);
        secureAuction = new SecureRefundAuction(AUCTION_DURATION);
        insecureRewards = new InsecureRewards();
        secureRewards = new SecureRewards();

        vm.deal(alice, 100 ether);
        vm.deal(bob, 100 ether);
    }

    // =====================================================================
    // VARIANT A: push-payment auction
    // =====================================================================

    // 1. The vulnerable auction works for honest bidders (the bug needs an attacker)
    function test_InsecureAuction_HonestBidding_Works() public {
        vm.prank(alice);
        insecureAuction.bid{value: 1 ether}();

        uint256 aliceBefore = alice.balance;
        vm.prank(bob);
        insecureAuction.bid{value: 2 ether}();

        assertEq(alice.balance, aliceBefore + 1 ether); // refunded immediately
        assertEq(insecureAuction.highestBidder(), bob);

        vm.warp(block.timestamp + AUCTION_DURATION);
        uint256 sellerBefore = address(this).balance;
        insecureAuction.finalize();
        assertEq(address(this).balance, sellerBefore + 2 ether);
    }

    // 2. VULNERABLE: a bidder that refuses refunds freezes the auction and wins at its own price
    function test_InsecureAuction_RevertingBidder_FreezesAuction() public {
        RevertingBidder attacker = new RevertingBidder();
        attacker.bid{value: 1 ether}(address(insecureAuction));
        assertEq(insecureAuction.highestBidder(), address(attacker));

        // Honest bidders offering far more are rejected: the refund to the attacker reverts
        vm.prank(alice);
        vm.expectRevert("refund failed");
        insecureAuction.bid{value: 10 ether}();

        vm.prank(bob);
        vm.expectRevert("refund failed");
        insecureAuction.bid{value: 50 ether}();

        assertEq(insecureAuction.highestBidder(), address(attacker));
        assertEq(insecureAuction.highestBid(), 1 ether);

        // The auction ends and the attacker wins for 1 ETH
        vm.warp(block.timestamp + AUCTION_DURATION);
        uint256 sellerBefore = address(this).balance;
        insecureAuction.finalize();

        assertEq(insecureAuction.highestBidder(), address(attacker));
        assertEq(address(this).balance, sellerBefore + 1 ether); // the seller got 1 ETH instead of 50
    }

    // 3. FIXED: the same attacker cannot block anyone, and only their own refund is stuck
    function test_SecureAuction_RevertingBidder_DoesNotFreeze() public {
        RevertingBidder attacker = new RevertingBidder();
        attacker.bid{value: 1 ether}(address(secureAuction));

        vm.prank(alice);
        secureAuction.bid{value: 10 ether}();
        vm.prank(bob);
        secureAuction.bid{value: 50 ether}();

        assertEq(secureAuction.highestBidder(), bob);
        assertEq(secureAuction.pendingReturns(address(attacker)), 1 ether);
        assertEq(secureAuction.pendingReturns(alice), 10 ether);

        // The attacker cannot collect their own refund. That is their problem, nobody else is affected.
        vm.prank(address(attacker));
        vm.expectRevert("withdraw failed");
        secureAuction.withdraw();
        assertEq(secureAuction.pendingReturns(address(attacker)), 1 ether);

        // Honest outbid bidders collect normally
        uint256 aliceBefore = alice.balance;
        vm.prank(alice);
        secureAuction.withdraw();
        assertEq(alice.balance, aliceBefore + 10 ether);

        // The seller is paid the winning bid
        vm.warp(block.timestamp + AUCTION_DURATION);
        secureAuction.finalize();
        uint256 sellerBefore = address(this).balance;
        secureAuction.withdraw();
        assertEq(address(this).balance, sellerBefore + 50 ether);
    }

    // 4. FIXED: a refund can only be collected once
    function test_SecureAuction_CannotWithdrawTwice() public {
        vm.prank(alice);
        secureAuction.bid{value: 1 ether}();
        vm.prank(bob);
        secureAuction.bid{value: 2 ether}();

        vm.prank(alice);
        secureAuction.withdraw();

        vm.prank(alice);
        vm.expectRevert("nothing to withdraw");
        secureAuction.withdraw();
    }

    // =====================================================================
    // VARIANT B: unbounded loop
    // =====================================================================

    // 5. The vulnerable contract works with a few honest holders
    function test_InsecureRewards_HonestDistribution_Works() public {
        _join(address(insecureRewards), alice);
        _join(address(insecureRewards), bob);
        _join(address(insecureRewards), carol);
        vm.deal(address(insecureRewards), 3 ether);

        uint256 aliceBefore = alice.balance;
        uint256 carolBefore = carol.balance;
        insecureRewards.distribute();

        assertEq(alice.balance, aliceBefore + 1 ether);
        assertEq(carol.balance, carolBefore + 1 ether);
    }

    // 6. VULNERABLE: one holder that refuses ETH blocks payments to everyone, permanently
    function test_InsecureRewards_RevertingHolder_BlocksEveryone() public {
        RevertingHolder attacker = new RevertingHolder();
        _join(address(insecureRewards), alice);
        _join(address(insecureRewards), bob);
        attacker.join(address(insecureRewards));
        vm.deal(address(insecureRewards), 3 ether);

        uint256 aliceBefore = alice.balance;
        vm.expectRevert("payment failed");
        insecureRewards.distribute();
        assertEq(alice.balance, aliceBefore); // honest holders get nothing
        assertEq(address(insecureRewards).balance, 3 ether); // the revenue is stuck

        // More revenue does not help: the poisoned holder is still in the list and cannot be removed
        vm.deal(address(insecureRewards), 6 ether);
        vm.expectRevert("payment failed");
        insecureRewards.distribute();
    }

    // 7. VULNERABLE: the gas cost of distribute() grows linearly with the number of holders
    function test_InsecureRewards_GasGrowsLinearlyWithHolders() public {
        uint256 g100 = _distributeGas(100, 0x10000);
        uint256 g500 = _distributeGas(500, 0x20000);
        uint256 g1000 = _distributeGas(1000, 0x30000);

        emit log_named_uint("distribute() gas with 100 holders ", g100);
        emit log_named_uint("distribute() gas with 500 holders ", g500);
        emit log_named_uint("distribute() gas with 1000 holders", g1000);

        // Roughly proportional to the holder count (a small fixed overhead makes it slightly under 5x and 2x)
        assertGt(g500, g100 * 4);
        assertGt(g1000, (g500 * 19) / 10);
    }

    // 8. VULNERABLE: enough holders and distribute() no longer fits in a block. The revenue is frozen.
    function test_InsecureRewards_SybilBloat_ExceedsBlockGasLimit() public {
        // Control: a small holder set fits easily inside the block gas limit
        InsecureRewards control = new InsecureRewards();
        _joinMany(address(control), 0x10000, 100);
        vm.deal(address(control), 1 ether);
        (bool okControl,) = address(control).call{gas: BLOCK_GAS_LIMIT}(abi.encodeWithSignature("distribute()"));
        assertTrue(okControl);

        // Attack: anyone can join, so an attacker adds thousands of addresses
        InsecureRewards bloated = new InsecureRewards();
        _joinMany(address(bloated), 0x100000, BLOAT_HOLDERS);
        vm.deal(address(bloated), 6 ether);

        (bool ok,) = address(bloated).call{gas: BLOCK_GAS_LIMIT}(abi.encodeWithSignature("distribute()"));
        assertFalse(ok); // runs out of gas
        assertEq(address(bloated).balance, 6 ether); // nothing was paid out, the funds are frozen
    }

    // 9. FIXED: the poisoned holder only blocks their own claim
    function test_SecureRewards_RevertingHolder_DoesNotBlockOthers() public {
        RevertingHolder attacker = new RevertingHolder();
        _join(address(secureRewards), alice);
        _join(address(secureRewards), bob);
        attacker.join(address(secureRewards));
        _fund(address(secureRewards), 3 ether);

        assertEq(secureRewards.pending(alice), 1 ether);
        assertEq(secureRewards.pending(bob), 1 ether);

        uint256 aliceBefore = alice.balance;
        vm.prank(alice);
        secureRewards.claim();
        assertEq(alice.balance, aliceBefore + 1 ether);

        uint256 bobBefore = bob.balance;
        vm.prank(bob);
        secureRewards.claim();
        assertEq(bob.balance, bobBefore + 1 ether);

        // The attacker cannot collect their own share. Nobody else is affected.
        vm.prank(address(attacker));
        vm.expectRevert("claim failed");
        secureRewards.claim();
        assertEq(secureRewards.pending(address(attacker)), 1 ether);
    }

    // 10. FIXED: claiming costs the same with 6,000 holders as with 3
    function test_SecureRewards_ClaimCostIsConstant_WithManyHolders() public {
        _joinMany(address(secureRewards), 0x100000, BLOAT_HOLDERS);
        _fund(address(secureRewards), 6 ether);

        address last = address(uint160(0x100000 + BLOAT_HOLDERS - 1));
        uint256 g = gasleft();
        vm.prank(last);
        secureRewards.claim();
        uint256 used = g - gasleft();

        emit log_named_uint("claim() gas with 6000 holders", used);
        assertLt(used, 100_000);
        assertEq(last.balance, 1 + 1e15); // 1 wei from the helper + 6 ETH / 6000 holders
    }

    // 11. FIXED: a late joiner does not receive revenue from before they joined
    function test_SecureRewards_LateJoinerGetsNoPastRewards() public {
        _join(address(secureRewards), alice);
        _fund(address(secureRewards), 1 ether);
        _join(address(secureRewards), bob);

        assertEq(secureRewards.pending(alice), 1 ether);
        assertEq(secureRewards.pending(bob), 0);

        _fund(address(secureRewards), 2 ether);
        assertEq(secureRewards.pending(alice), 2 ether);
        assertEq(secureRewards.pending(bob), 1 ether);
    }

    // 12. FIXED: payouts never exceed the revenue received (only rounding dust is left behind)
    function test_SecureRewards_PayoutsNeverExceedFunding() public {
        _join(address(secureRewards), alice);
        _join(address(secureRewards), bob);
        _join(address(secureRewards), carol);

        uint256 amount = 10 ether + 1;
        _fund(address(secureRewards), amount);

        uint256 total = secureRewards.pending(alice) + secureRewards.pending(bob) + secureRewards.pending(carol);
        assertLe(total, amount);
        assertLt(amount - total, 3); // less than one wei per holder is left over

        vm.prank(alice);
        secureRewards.claim();
        vm.prank(bob);
        secureRewards.claim();
        vm.prank(carol);
        secureRewards.claim();

        assertEq(address(secureRewards).balance, amount - total); // only dust remains (2 wei)
    }

    // =====================================================================
    // helpers
    // =====================================================================

    function _join(address target, address who) internal {
        vm.prank(who);
        IJoinable(target).join();
    }

    /// @dev Joins `count` distinct addresses starting at `base`. Each gets 1 wei so it is a normal, non-empty account.
    function _joinMany(address target, uint256 base, uint256 count) internal {
        for (uint256 i = 0; i < count; i++) {
            address holder = address(uint160(base + i));
            vm.deal(holder, 1);
            vm.prank(holder);
            IJoinable(target).join();
        }
    }

    function _fund(address target, uint256 amount) internal {
        (bool ok,) = target.call{value: amount}("");
        require(ok, "fund failed");
    }

    function _distributeGas(uint256 holders, uint256 base) internal returns (uint256 used) {
        InsecureRewards r = new InsecureRewards();
        _joinMany(address(r), base, holders);
        vm.deal(address(r), holders * 1e15);

        uint256 g = gasleft();
        r.distribute();
        used = g - gasleft();
    }
}
