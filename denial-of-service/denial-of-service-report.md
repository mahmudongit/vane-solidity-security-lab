# Security Audit Report: Denial of Service via Push Payments and Unbounded Loops

**Auditor:** Vane (@vanebuilds_)
**Scope:** `InsecureRefundAuction.sol`, `InsecureRewards.sol` (vulnerable); `DoSAttackers.sol` (attackers); `SecureRefundAuction.sol`, `SecureRewards.sol` (fixes)
**Classification:** Denial of Service (failed external call, unbounded iteration, block gas limit)
**Status:** ⚠️ Pending `forge test`. The accounting values below were checked in a Python model; gas figures can only come from a real run. Replace this line once the suite has been run.

---

## 1. Executive Summary

A contract is denied service when a critical function can no longer complete, so funds or functionality are stuck. This module covers two ways it happens, both with an attacker who needs almost no capital:

| Variant | Contract | What the attacker does | Result |
|---|---|---|---|
| A. Push payment | `InsecureRefundAuction` | Bids from a contract whose `receive()` reverts | Every later bid reverts at the refund. The attacker wins at their own price |
| B. Unbounded loop | `InsecureRewards` | Joins with a contract that rejects ETH, or joins with thousands of addresses | `distribute()` reverts or runs out of gas. Revenue is frozen |

The fix for both is the **pull payment (withdrawal) pattern**: the contract records what each user is owed and never sends ETH to several parties in one call. A failing or absent receiver can then only block themselves.

| Metric | Value |
|---|---|
| Vulnerability | Denial of service through failed external calls and unbounded loops |
| Severity | High (funds frozen, or an auction won at an attacker-chosen price) |
| Attacker cost | One bid, or gas to register addresses |
| Preconditions | A critical function pays several recipients in one transaction, or depends on an external call to a user-chosen address |

---

## 2. Vulnerability Overview

Two facts make these bugs possible:

1. **A call to a user-chosen address can fail on purpose.** If the address is a contract, its `receive()` or fallback can revert. A transaction that requires that call to succeed hands control of its success to that address.
2. **Every block has a gas limit.** A loop whose length is controlled by users can be made too long to fit in one block. A function that cannot fit in a block can never succeed.

The result looks like a frozen contract, not a theft, and is often permanent because the contract cannot be upgraded or the stuck function is the only way out.

---

## 3. Variant A: Push-Payment Auction

### 3.1 Vulnerable contract: InsecureRefundAuction

**File:** `src/InsecureRefundAuction.sol`

```solidity
function bid() external payable {
    require(block.timestamp < endTime, "auction ended");
    require(msg.value > highestBid, "bid too low");

    address previousBidder = highestBidder;
    uint256 previousBid = highestBid;
    highestBidder = msg.sender;
    highestBid = msg.value;

    if (previousBidder != address(0)) {
        (bool ok,) = previousBidder.call{value: previousBid}("");
        require(ok, "refund failed");     // VULNERABLE: the previous bidder decides if this succeeds
    }
}
```

**Root cause:** a new bid is only accepted if the refund to the previous highest bidder succeeds. The previous bidder controls that outcome.

### 3.2 Attack: RevertingBidder

**File:** `src/DoSAttackers.sol`

1. The attacker contract bids 1 ETH. It becomes the highest bidder.
2. An honest user bids 10 ETH. The auction tries to refund the attacker. The attacker's `receive()` reverts, so the whole bid reverts with `refund failed`.
3. The same happens for a 50 ETH bid, and for every bid after it.
4. When the auction ends, the attacker is the winner at 1 ETH. The seller receives 1 ETH.

### 3.3 Proof of concept

```solidity
attacker.bid{value: 1 ether}(address(insecureAuction));

vm.expectRevert("refund failed");
insecureAuction.bid{value: 50 ether}();           // honest bid is rejected

vm.warp(block.timestamp + AUCTION_DURATION);
insecureAuction.finalize();
assertEq(insecureAuction.highestBidder(), address(attacker));   // wins for 1 ETH
```

---

## 4. Variant B: Unbounded Loop

### 4.1 Vulnerable contract: InsecureRewards

**File:** `src/InsecureRewards.sol`

```solidity
function distribute() external {
    uint256 n = holders.length;
    uint256 share = address(this).balance / n;
    for (uint256 i = 0; i < n; i++) {                    // VULNERABLE: length is user-controlled
        (bool ok,) = holders[i].call{value: share}("");
        require(ok, "payment failed");                   // VULNERABLE: one failure reverts all
    }
}
```

`join()` is open to anyone, and holders cannot be removed.

### 4.2 Two attacks

**Poisoned holder.** The attacker joins with a contract that rejects ETH. `distribute()` pays the holders before it, then reverts when it reaches the attacker, which undoes every payment. New revenue does not help, because the attacker stays in the list.

**Sybil bloat.** The attacker joins thousands of addresses. The cost of `distribute()` grows with each one. Once it is more than a block can hold, it fails with out-of-gas every time and the revenue is frozen.

### 4.3 Proof of concept

```solidity
// Gas grows linearly with holders (test logs the exact figures)
uint256 g100  = _distributeGas(100,  0x10000);
uint256 g500  = _distributeGas(500,  0x20000);
uint256 g1000 = _distributeGas(1000, 0x30000);

// 6,000 holders: the call no longer fits in an illustrative 30M-gas block
(bool ok,) = address(bloated).call{gas: BLOCK_GAS_LIMIT}(abi.encodeWithSignature("distribute()"));
assertFalse(ok);
assertEq(address(bloated).balance, 6 ether);              // nothing paid, funds frozen
```

To estimate where a real chain hits its limit, divide its block gas limit by `g1000 / 1000`, the measured gas per holder. The 30M limit in the test is illustrative; check the limit of the chain you care about.

---

## 5. Impact Assessment

| Factor | Rating | Notes |
|---|---|---|
| Severity | High | Funds frozen indefinitely, or an auction won at an attacker's price |
| Likelihood | High where joining or bidding is open to anyone | The attacker needs one contract |
| Attack cost | Very low | One bid, or gas to add addresses |
| Affected users | Every holder or bidder | One bad entry blocks all of them |

### Real-World Parallels

| Incident | Date | Reported amount | What happened |
|---|---|---|---|
| GovernMental | 2016 | about 1,100 ETH | A payout function iterated over all creditors. As the list grew, its gas cost exceeded the block gas limit and the jackpot could not be paid out |
| AkuDreams / Akutars | April 2022 | 11,539 ETH (about $34M) | Refunds were processed in a loop that sent ETH to every bidder, so a bidder contract that reverted could block it. A griefing bid did block refunds for a time. The permanent $34M lock came from a **separate** accounting bug in `claimProjectFunds` that made the project's proceeds impossible to withdraw |

Treat dollar figures as approximate. For Akutars, the DoS flaw and the permanent lock are two different bugs, as described in BlockSec's analysis.

---

## 6. Mitigation Analysis

### 6.1 Fix: pull over push

**Auction** (`src/SecureRefundAuction.sol`): a new bid only records what the previous bidder is owed. Each user collects with `withdraw()`.

```solidity
if (highestBidder != address(0)) {
    pendingReturns[highestBidder] += highestBid;       // credit, do not call
}
...
function withdraw() external {
    uint256 amount = pendingReturns[msg.sender];
    require(amount > 0, "nothing to withdraw");
    pendingReturns[msg.sender] = 0;                    // effects before interaction
    (bool ok,) = msg.sender.call{value: amount}("");
    require(ok, "withdraw failed");
}
```

**Rewards** (`src/SecureRewards.sol`): no array and no loop. Revenue adds to a running `accPerHolder`; each holder claims their own share.

```solidity
receive() external payable {
    if (holderCount > 0) accPerHolder += (msg.value * PRECISION) / holderCount;
}
function claim() external {
    uint256 owed = pending(msg.sender);
    rewardDebt[msg.sender] += owed * PRECISION;        // effects before interaction
    (bool ok,) = msg.sender.call{value: owed}("");
    require(ok, "claim failed");
}
```

**Why this is the most effective fix:** it removes the cause in both variants. No call to an untrusted address sits on the path other users depend on, and claiming costs the same with 6,000 holders as with 3. A holder that cannot receive ETH can only block their own claim.

### 6.2 Alternatives (not implemented)

- **Bounded batches / pagination.** Pay a fixed number of holders per call and keep a cursor. It avoids the gas limit but a single reverting recipient still blocks the batch, and it needs someone to keep calling it. Akutars' refund loop used a progress cursor and was still blockable.
- **try/catch with a credit fallback.** Attempt the push; if it fails, record the amount as owed. It keeps the convenience of push payments but adds complexity and still spends gas on every failing recipient.
- **Limiting the gas forwarded** to the recipient. It limits what a recipient can do but can break legitimate contract wallets.

### 6.3 Limits of the fix

1. **Pull payments do not remove every DoS.** A contract that depends on an external token transfer or a strict balance check can still be blocked in other ways.
2. **Users must claim.** That costs them gas and some will never do it.
3. **Accounting is more complex.** The accumulator uses 1e18 scaling and leaves rounding dust (for example 2 wei in the dust test). A mistake there is a new bug.
4. **Lab simplifications.** `SecureRewards` leaves revenue received while there are no holders unallocated, and holders cannot leave.

---

## 7. Test Results

| Test | Contract | Expected result |
|---|---|---|
| `test_InsecureAuction_HonestBidding_Works` | Vulnerable auction | Works for honest bidders |
| `test_InsecureAuction_RevertingBidder_FreezesAuction` | Vulnerable auction | 10 and 50 ETH bids revert; attacker wins at 1 ETH |
| `test_SecureAuction_RevertingBidder_DoesNotFreeze` | Fixed auction | Honest bids succeed; only the attacker's refund is stuck |
| `test_SecureAuction_CannotWithdrawTwice` | Fixed auction | Second withdrawal reverts |
| `test_InsecureRewards_HonestDistribution_Works` | Vulnerable rewards | 3 holders get 1 ETH each |
| `test_InsecureRewards_RevertingHolder_BlocksEveryone` | Vulnerable rewards | `distribute()` reverts; honest holders get nothing |
| `test_InsecureRewards_GasGrowsLinearlyWithHolders` | Vulnerable rewards | Logs gas for 100/500/1000 holders; roughly proportional |
| `test_InsecureRewards_SybilBloat_ExceedsBlockGasLimit` | Vulnerable rewards | 100 holders fit; 6,000 holders run out of gas |
| `test_SecureRewards_RevertingHolder_DoesNotBlockOthers` | Fixed rewards | Honest holders claim; attacker's own claim reverts |
| `test_SecureRewards_ClaimCostIsConstant_WithManyHolders` | Fixed rewards | One claim with 6,000 holders costs under 100,000 gas |
| `test_SecureRewards_LateJoinerGetsNoPastRewards` | Fixed rewards | Late joiner starts at zero |
| `test_SecureRewards_PayoutsNeverExceedFunding` | Fixed rewards | Payouts at most the revenue; 2 wei dust left |

The accounting values (1 ETH each, late-joiner values, 2 wei dust, and zero overpayment in 20,000 random runs) were verified in a Python model. The gas figures and the out-of-gas result depend on the EVM and have **not** been confirmed. Run `forge test -vv` and update the status line at the top of this report.

---

## 8. Recommendations

1. Never make a critical function depend on an external call to a user-chosen address succeeding.
2. Never loop over an array that users can grow. If you must, bound it and track progress.
3. Prefer pull payments: record what is owed and let each user withdraw it.
4. Update state before sending ETH (checks-effects-interactions).
5. Test with attacker contracts that revert, and with arrays large enough to hit the block gas limit.

---

## 9. References

- Ethereum Foundation, "Smart Contract Security" (June 2016), including an auction example with the push-payment problem: https://blog.ethereum.org/2016/06/10/smart-contract-security
- OpenZeppelin forum, list of smart contract post-mortems (GovernMental entry): https://forum.openzeppelin.com/t/list-of-ethereum-smart-contracts-post-mortems/1191
- Solidified, "The state of Ponzi schemes" (GovernMental): https://medium.com/solidified/the-state-of-ponzi-schemes-98dde4518431
- BlockSec, "How Akutar NFT Loses $34,000,000 USD": https://blocksec.com/blog/how-akutar-nft-loses-34-m-usd
- Halborn, "Explained: The Akutars NFT Incident": https://www.halborn.com/blog/post/explained-the-akutars-nft-incident-april-2022
- The Block, AkuDreams coverage: https://www.theblock.co/news/ecosystems/2022-04-23-smart-contract-mistake-locks-up-34-million-of-eth-for-nft-project-143198

---

*Report prepared by Vane. Educational lab module. Do not deploy the vulnerable contracts with real funds.*
