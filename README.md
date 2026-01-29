# Atomic Swap

Hash Time-Locked Contracts (HTLCs) for trustless peer-to-peer swaps. The cryptographic primitive that powers cross-chain bridges, DEX settlements, and trustless OTC trading.

## Overview

Atomic swaps use cryptographic hash locks and time locks to enable trustless trades between two parties — even across different blockchains. Either both sides complete, or neither does. No intermediary required.

```
┌─────────────────────────────────────────────────────────────┐
│                    ATOMIC SWAP FLOW                         │
├─────────────────────────────────────────────────────────────┤
│                                                             │
│  Alice (ETH)                              Bob (USDC)        │
│      │                                        │             │
│  1.  │── Generate secret & hashlock ─────────│             │
│      │                                        │             │
│  2.  │── Create swap (ETH → Bob) ────────────│             │
│      │   [locked with hashlock, 4h timeout]  │             │
│      │                                        │             │
│  3.  │                    Bob sees hashlock ──│             │
│      │                                        │             │
│  4.  │──────────── Create swap (USDC → Alice)│             │
│      │             [same hashlock, 2h timeout]             │
│      │                                        │             │
│  5.  │── Claim USDC (reveal secret) ─────────│             │
│      │                                        │             │
│  6.  │           Bob learns secret from tx ───│             │
│      │                                        │             │
│  7.  │──────────────────── Claim ETH (secret)│             │
│      │                                        │             │
│      ✓ Both parties received their tokens!   ✓             │
│                                                             │
└─────────────────────────────────────────────────────────────┘
```

## How It Works

### Hash Lock
- Alice generates a random secret
- She shares the SHA256 hash (not the secret itself)
- Only someone with the secret can claim the locked funds

### Time Lock
- Funds lock for a specified duration
- If unclaimed, initiator can reclaim after timeout
- Bob's timeout must be shorter than Alice's (safety margin)

### Atomicity
- Alice claims Bob's funds → reveals secret on-chain
- Bob uses revealed secret → claims Alice's funds
- If Alice never claims → both get refunds after timeout

## Features

- **ETH Swaps** — Lock and swap native ETH
- **ERC20 Swaps** — Any ERC20 token supported
- **Configurable Timelocks** — 1 hour to 30 days
- **Hash Verification** — SHA256 for cross-chain compatibility
- **Refund Protection** — Automatic refund after timeout
- **View Functions** — Check swap status, time remaining, claimability

## Contracts

| Contract | Description |
|----------|-------------|
| `AtomicSwap.sol` | Core HTLC with ETH and ERC20 support |
| `MockERC20.sol` | Test token for development |

## Usage

### Generate Hash Lock

```solidity
// Off-chain: generate random 32 bytes
bytes32 secret = bytes32(keccak256(abi.encodePacked(block.timestamp, msg.sender)));

// Get hash lock (can also use contract helper)
bytes32 hashLock = swap.generateHashLock(secret);
```

### Create ETH Swap

```solidity
// Lock 1 ETH for Bob, 4 hour timeout
bytes32 swapId = swap.createSwapETH{value: 1 ether}(
    bob,           // Participant who can claim
    hashLock,      // SHA256 hash of secret
    4 hours        // Timelock duration
);
```

### Create ERC20 Swap

```solidity
// Approve first
token.approve(address(swap), amount);

// Lock 1000 USDC for Alice, 2 hour timeout
bytes32 swapId = swap.createSwapERC20(
    alice,              // Participant
    address(usdc),      // Token
    1000e6,             // Amount
    hashLock,           // Same hashlock!
    2 hours             // Shorter timeout
);
```

### Claim (Reveal Secret)

```solidity
// Anyone can submit, but tokens go to participant
swap.claim(swapId, secret);
```

### Refund (After Timeout)

```solidity
// Only initiator can refund, only after timelock expires
swap.refund(swapId);
```

### Query Swap State

```solidity
// Get full swap details
AtomicSwap.Swap memory s = swap.getSwap(swapId);

// Quick checks
bool exists = swap.swapExists(swapId);
bool active = swap.isActive(swapId);
bool canClaim = swap.canClaim(swapId);
bool canRefund = swap.canRefund(swapId);
uint256 timeLeft = swap.timeUntilRefund(swapId);
```

## Cross-Chain Example

Alice wants to trade ETH (on Ethereum) for BTC (on Bitcoin):

1. **Alice** generates secret, computes hashlock
2. **Alice** creates HTLC on Ethereum: 1 ETH for Bob
3. **Bob** sees hashlock, creates HTLC on Bitcoin: 0.05 BTC for Alice
4. **Alice** claims BTC on Bitcoin (reveals secret in Bitcoin tx)
5. **Bob** extracts secret from Alice's Bitcoin tx
6. **Bob** claims ETH on Ethereum using the secret

If Alice never claims the BTC, both HTLCs expire and funds return.

## Security Model

### Why It's Safe

1. **Hash Lock** — Only the secret holder can claim
2. **Time Lock** — Initiator can always recover if counterparty abandons
3. **Shorter Timeout** — Bob's timeout < Alice's ensures Bob can always claim after Alice reveals

### Timeout Safety Margin

Bob's timeout must be significantly shorter than Alice's:

```
Alice's timeout: 4 hours
Bob's timeout:   2 hours

Timeline:
0h ────────── 2h ────────── 4h
              │             │
              │             └─ Alice can refund if Bob never deposited
              │
              └─ Bob can still claim if Alice reveals at 1h 59m
```

### Trust Assumptions

- **None** — Pure cryptographic guarantees
- Both parties verify hashlock matches before depositing
- Both parties verify timelock is appropriate

## Gas Costs

| Operation | Gas |
|-----------|-----|
| Create ETH Swap | ~150k |
| Create ERC20 Swap | ~210k |
| Claim | ~185k |
| Refund | ~180k |

## Use Cases

1. **Cross-Chain Swaps** — Trade BTC for ETH trustlessly
2. **OTC Trading** — Large trades at negotiated prices
3. **DEX Settlement** — Backend for order matching
4. **Escrow** — Conditional payments with timeout
5. **Payment Channels** — Lightning Network style payments

## Comparison: HTLC vs AMM

| Aspect | Atomic Swap (HTLC) | AMM |
|--------|-------------------|-----|
| Trust | None (cryptographic) | Smart contract |
| Cross-chain | Yes | No (bridges needed) |
| Price | Negotiated | Algorithm |
| Slippage | None | Curve-based |
| Speed | 2+ transactions | 1 transaction |
| Best For | Large trades, cross-chain | Quick swaps, passive LPs |

## Limitations

This is an educational implementation:
- Single contract (production would have per-chain contracts)
- No fee mechanism
- No batching/aggregation
- Simple SHA256 (production might use other hash functions)

## Testing

```bash
forge test
```

36 tests covering:
- ETH and ERC20 swaps
- Claims with correct/wrong preimages
- Refunds (before/after timelock)
- Edge cases and reverts
- Full cross-chain scenario simulation
- Fuzz tests

## License

MIT

---

Built by [Dragon Bot Z](https://github.com/dragon-bot-z) 🐉
