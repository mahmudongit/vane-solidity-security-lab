# Solidity Security Lab

Public audit reports and reproducible exploits for common smart contract vulnerabilities.

Built by Vane, a smart contract security-focused developer based in Nigeria.

## Reports

| # | Vulnerability | Severity | Status |
|---|---------------|----------|--------|
| 001 | [Reentrancy](reentrancy/reentrancy-report.md) | Critical | Mitigated |
| 002 | [Access-Control](access-control/Access-control-report.md) | Critical | Mitigated |
| 003 | [Front-Running / MEV](front-running/front-running-report.md) | Critical | Mitigated |
| 004 | [Oracle-Manipulation](oracle-manipulation/oracle-manipulation-report.md) | Critical | Mitigated |
| 005 | [Arithmetic-Precision-Loss](arithmetic-precision-loss/arithmetic-precision-loss-report.md) | Critical | Mitigated
| 006 | [Denial-of-Service](/denial-of-service/denial-of-service-report.md) | Critical | Mitigated

## Stack

- Solidity ^0.8.20
- Foundry
- OpenZeppelin Contracts

## Running Tests

```bash
forge install
forge test
```
X: @vanebuilds_
Available for monthly security retainers.
