# Flash Loan Liquidity Protocol

A decentralized lending platform built on the Stacks blockchain that enables instant, uncollateralized loans with atomic repayment guarantees. The protocol allows liquidity providers to earn fees by depositing STX into a shared pool that borrowers can access through trustless flash loans.

## Overview

Flash loans are uncollateralized loans that must be borrowed and repaid within the same transaction. This protocol implements a secure flash loan system with reentrancy protection, pause mechanisms, and transparent fee distribution to liquidity providers.

## Core Features

### Liquidity Provision
- Deposit STX to receive proportional shares in the liquidity pool
- Shares represent ownership and entitlement to protocol fees
- Minimum deposit threshold of 1,000 microSTX
- Automatic fee accrual based on share ownership

### Flash Loan Execution
- Borrow up to 100,000,000,000 microSTX per transaction
- 0.30% fee (30 basis points) on borrowed amount
- Atomic repayment requirement enforced within same transaction
- Reentrancy protection to prevent exploit attacks

### Fee Distribution
- Fees distributed proportionally to share holders
- Withdraw earned fees at any time
- Separate fee pool tracking for transparent accounting

### Protocol Security
- Owner-controlled pause functionality for emergency situations
- Reentrancy guard on flash loan execution
- Comprehensive input validation on all operations
- Slippage protection on liquidity removal

## Contract Architecture

### State Variables

**Pool Metrics**
- `pool-total-balance`: Total STX liquidity available
- `shares-supply-total`: Total shares issued to providers
- `fees-pool-undistributed`: Accumulated fees awaiting distribution
- `lifetime-loans-count`: Total flash loans executed
- `lifetime-volume-total`: Cumulative loan volume

**Protocol Controls**
- `reentrancy-guard-active`: Flash loan execution lock
- `protocol-is-paused`: Emergency pause state

### Data Maps

**liquidity-provider-positions**
Tracks each provider's position in the pool:
- `shares-owned`: Number of shares held
- `first-deposit-height`: Block height of initial deposit

**borrower-activity-records**
Records borrowing history:
- `loans-received-count`: Number of loans taken
- `total-amount-borrowed`: Cumulative borrow amount
- `total-fees-paid`: Total fees contributed

**fee-claims-history**
Tracks historical fee withdrawals:
- `cumulative-fees-claimed`: Total fees withdrawn by provider

## Public Functions

### add-liquidity
```clarity
(add-liquidity (stx-amount uint))
```
Deposit STX to receive proportional shares in the liquidity pool.

**Parameters:**
- `stx-amount`: Amount of STX to deposit (minimum 1,000 microSTX)

**Returns:** Number of shares minted

**Validations:**
- Protocol must not be paused
- Amount must exceed minimum deposit threshold
- Share calculation must yield positive shares

### remove-liquidity
```clarity
(remove-liquidity (shares-to-burn uint) (min-stx-out uint))
```
Burn shares to withdraw STX and accumulated fees.

**Parameters:**
- `shares-to-burn`: Number of shares to redeem
- `min-stx-out`: Minimum STX expected (slippage protection)

**Returns:** Total STX received (principal + fees)

**Validations:**
- Protocol must not be paused
- Caller must have sufficient shares
- STX returned must meet minimum threshold
- Pool must have sufficient liquidity

### execute-flash-loan
```clarity
(execute-flash-loan (borrow-amount uint) (recipient-contract <flash-loan-recipient-trait>))
```
Execute a flash loan by borrowing funds that must be repaid in the same transaction.

**Parameters:**
- `borrow-amount`: Amount of STX to borrow
- `recipient-contract`: Contract implementing flash-loan-recipient-trait

**Returns:** Tuple with loan-amount and fee-amount

**Flow:**
1. Validates request and checks liquidity
2. Activates reentrancy guard
3. Transfers STX to recipient contract
4. Calls recipient's execute-flash-loan callback
5. Verifies repayment with fee
6. Updates protocol state and statistics

**Validations:**
- Protocol must not be paused
- Reentrancy guard must not be active
- Amount must be within valid range
- Pool must have sufficient liquidity
- Recipient must not be the protocol itself
- Callback must execute successfully
- Full repayment with fee must be received

### withdraw-earned-fees
```clarity
(withdraw-earned-fees)
```
Withdraw accumulated protocol fees earned from flash loans.

**Returns:** Amount of fees withdrawn

**Validations:**
- Caller must be a liquidity provider
- Must have unclaimed fees available
- Fee pool must have sufficient balance

### pause-all-operations
```clarity
(pause-all-operations)
```
Emergency pause all protocol operations. Owner only.

### unpause-all-operations
```clarity
(unpause-all-operations)
```
Resume protocol operations after pause. Owner only.

## Read-Only Functions

### get-pool-status
Returns current protocol statistics:
- `liquidity-available`: Total STX in pool
- `shares-outstanding`: Total shares issued
- `fees-pending-distribution`: Undistributed fees
- `paused`: Protocol pause state
- `loans-executed`: Lifetime loan count
- `volume-all-time`: Cumulative volume

### get-provider-info
```clarity
(get-provider-info (provider-principal principal))
```
Returns detailed information about a liquidity provider's position.

**Returns:**
- `shares-balance`: Number of shares owned
- `stx-equivalent`: Current STX value of shares
- `unclaimed-fees`: Fees available to withdraw
- `total-value`: Combined value of position and fees
- `joined-at-height`: Block height of first deposit

### get-borrower-info
```clarity
(get-borrower-info (borrower-principal principal))
```
Returns borrowing history for a specific address.

### estimate-loan-cost
```clarity
(estimate-loan-cost (amount uint))
```
Calculate the fee and total repayment required for a loan amount.

**Returns:**
- `loan-principal`: Requested amount
- `fee-charged`: Fee in microSTX
- `total-due`: Amount + fee
- `rate-bps`: Fee rate in basis points

### convert-shares-to-stx
```clarity
(convert-shares-to-stx (share-count uint))
```
Calculate STX value of a given number of shares.

### check-protocol-health
Returns boolean indicating if protocol is operational (not paused, not in reentrancy, has liquidity).

### get-borrowing-capacity
Returns current maximum borrowable amount based on available liquidity and protocol limits.

### get-protocol-parameters
Returns protocol configuration constants.

## Error Codes

| Code | Constant | Description |
|------|----------|-------------|
| u200 | ERR-UNAUTHORIZED-ACCESS | Caller lacks required permissions |
| u201 | ERR-INSUFFICIENT-POOL-LIQUIDITY | Pool lacks required liquidity |
| u202 | ERR-LOAN-REPAYMENT-FAILED | Flash loan not fully repaid |
| u203 | ERR-INVALID-LOAN-AMOUNT | Invalid or zero amount |
| u204 | ERR-NO-PROVIDER-LIQUIDITY | No liquidity position found |
| u205 | ERR-INSUFFICIENT-SHARE-BALANCE | Insufficient shares to burn |
| u206 | ERR-REENTRANCY-DETECTED | Concurrent flash loan attempt |
| u207 | ERR-RECIPIENT-CALLBACK-FAILED | Recipient execution failed |
| u208 | ERR-INVALID-RECIPIENT-CONTRACT | Invalid recipient address |
| u209 | ERR-PROTOCOL-PAUSED | Protocol operations paused |
| u210 | ERR-INVALID-FEE-CALCULATION | Fee calculation error |
| u211 | ERR-ZERO-SHARES-CALCULATED | Share calculation yielded zero |
| u212 | ERR-BELOW-MINIMUM-DEPOSIT | Deposit below minimum threshold |
| u213 | ERR-SLIPPAGE-TOLERANCE-EXCEEDED | Withdrawal below minimum |
| u214 | ERR-INVALID-TRAIT-IMPLEMENTATION | Invalid trait implementation |

## Protocol Parameters

| Parameter | Value | Description |
|-----------|-------|-------------|
| loan-fee-rate-bps | 30 | Fee rate (0.30%) |
| fee-denominator | 10,000 | Basis point denominator |
| min-deposit-threshold | 1,000 | Minimum deposit in microSTX |
| max-loan-size | 100,000,000,000 | Maximum flash loan size |
| share-precision-multiplier | 1,000,000 | Share calculation precision |

## Flash Loan Recipient Interface

Contracts receiving flash loans must implement the flash-loan-recipient-trait:

```clarity
(define-trait flash-loan-recipient-trait
  (
    (execute-flash-loan (uint principal) (response bool uint))
  )
)
```

**Implementation Requirements:**
- Accept loan amount and lender address as parameters
- Execute arbitrage, refinancing, or other operations
- Repay loan principal plus fee before returning
- Return (ok true) on successful execution