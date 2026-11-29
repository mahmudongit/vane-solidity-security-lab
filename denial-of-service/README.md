# Denial of Service

Two ways a contract gets stuck: a push payment to a bidder that refuses ETH, and a payout loop that is poisoned or grows too long for one block. Both are fixed with pull payments.

## Files

| Path | Role |
|---|---|
| `src/InsecureRefundAuction.sol` | Vulnerable: refunds the previous bidder inside `bid()` |
| `src/SecureRefundAuction.sol` | Fixed: records refunds, users call `withdraw()` |
| `src/InsecureRewards.sol` | Vulnerable: `distribute()` pays every holder in one loop |
| `src/SecureRewards.sol` | Fixed: running per-holder accumulator, each holder calls `claim()` |
| `src/DoSAttackers.sol` | Attackers: `RevertingBidder`, `RevertingHolder` |
| `test/DenialOfService.t.sol` | Exploit, fix, gas-growth and accounting tests |
| `denial-of-service-report.md` | Full write-up |

## Running

```bash
forge install foundry-rs/forge-std --no-git
forge test -vv
```

`-vv` prints the gas figures logged by the gas-growth tests. This module has no OpenZeppelin dependency.
