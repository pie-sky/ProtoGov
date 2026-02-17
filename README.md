# ProtoGov

Comprehensive DAO infrastructure for protocol upgrades, treasury management, and multi-stage voting execution, built on the Stacks blockchain in Clarity.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Technical Specifications](#technical-specifications)
- [Installation](#installation)
- [Usage Examples](#usage-examples)
- [Contract Functions Documentation](#contract-functions-documentation)
- [Deployment Guide](#deployment-guide)
- [Security Notes](#security-notes)

---

## Overview

ProtoGov is a production-ready DAO governance smart contract written in Clarity 3 for the Stacks blockchain. It provides the full lifecycle infrastructure required to run an on-chain decentralized autonomous organization, including proposal creation, token-weighted voting with delegation, timelocked execution, treasury controls, guardian veto powers, and parameter management.

The contract is self-contained and requires no external dependencies beyond the native Stacks fungible token primitives. Governance parameters are themselves governed by on-chain proposals, making ProtoGov fully self-sovereign after deployment.

---

## Features

### Multi-Stage Proposal Lifecycle

Proposals move through seven distinct stages with strict transition rules:

| Stage | Value | Description |
|-------|-------|-------------|
| DRAFT | 0 | Reserved for future draft flow |
| ACTIVE | 1 | Voting window is open |
| QUEUED | 2 | Passed and awaiting timelock expiry |
| EXECUTED | 3 | Successfully executed on-chain |
| DEFEATED | 4 | Failed to meet quorum or approval threshold |
| CANCELLED | 5 | Withdrawn by the proposer |
| VETOED | 6 | Blocked by the guardian before execution |

### Proposal Types

- **General (TYPE-GENERAL)**: Open-ended governance signals and text proposals.
- **Treasury (TYPE-TREASURY)**: Propose disbursement of STX funds from the DAO treasury to a specified recipient, subject to a per-proposal spending cap.
- **Parameter (TYPE-PARAM)**: Modify live governance configuration values via the `apply-param-change` mechanism.
- **Upgrade (TYPE-UPGRADE)**: Trigger external protocol upgrade calls via the `governable-trait` interface.

### Governance Token (gov-token)

A native Stacks fungible token (`gov-token`) represents voting power. Tokens are minted by the contract owner during bootstrap. Token balances determine base voting weight; delegation accumulates additional weight on a delegate's account.

### Delegation System

Any token holder can delegate their full voting power to another address without transferring tokens. Delegated power stacks on the delegate's account. Delegation can be removed at any time with `undelegate`, immediately restoring the delegator's own voting weight.

### Treasury Management

STX deposits are accepted from any address via `deposit-treasury`. Treasury proposals enforce two safety checks:

1. The requested amount cannot exceed the current tracked balance.
2. The requested amount cannot exceed the configured `max-treasury-spend-pct` of the total balance per proposal.

All disbursements are recorded in a persistent map for auditability.

### Timelocked Execution

Passed proposals enter a queue period before execution. This gives stakeholders time to observe upcoming changes and guardians time to exercise veto power. The default timelock is 144 blocks (approximately one day at one block per minute on Stacks).

### Guardian Veto

A designated guardian address can veto any queued proposal before it is executed. The guardian is initially set to the contract deployer and can be rotated by the owner via `set-guardian`.

### Proposal Bond

Proposers lock an STX bond (default 1,000,000 micro-STX, i.e., 1 STX) when creating a proposal. The bond is refunded on cancellation or successful execution. On defeat, the bond is also refunded via `finalize-voting`.

### On-Chain Parameter Governance

Six governance parameters are adjustable through `TYPE-PARAM` proposals:

| Parameter | Default | Valid Range | Description |
|-----------|---------|-------------|-------------|
| `voting-period` | 1440 blocks | 144 - 20160 | Duration of the voting window |
| `timelock-period` | 144 blocks | 10 - 2880 | Mandatory delay after passing before execution |
| `quorum-threshold` | 10% | 1 - 100 | Minimum participation as a percentage of token supply |
| `approval-threshold` | 60% | 1 - 100 | Minimum FOR percentage of FOR + AGAINST votes |
| `proposal-bond` | 1,000,000 uSTX | unrestricted | Bond required to create a proposal |
| `max-treasury-spend-pct` | 20% | 1 - 100 | Maximum single-proposal treasury disbursement |

---

## Technical Specifications

| Property | Value |
|----------|-------|
| Blockchain | Stacks |
| Language | Clarity 3 |
| Epoch | Latest (Stacks 3.x) |
| Contract File | `ProtoGov_contract/contracts/ProtoGov.clar` |
| Governance Token | `gov-token` (fungible, native) |
| Test Framework | Vitest + Clarinet SDK (`vitest-environment-clarinet`) |
| SDK | `@hirosystems/clarinet-sdk` ^3.6.0 |
| Stacks Transactions | `@stacks/transactions` ^7.2.0 |

### Error Codes

| Constant | Code | Meaning |
|----------|------|---------|
| `ERR-NOT-AUTHORIZED` | u100 | Caller is not permitted for this action |
| `ERR-PROPOSAL-NOT-FOUND` | u101 | Proposal ID does not exist |
| `ERR-PROPOSAL-NOT-ACTIVE` | u102 | Proposal is not in the active stage |
| `ERR-ALREADY-VOTED` | u103 | Caller has already voted on this proposal |
| `ERR-INSUFFICIENT-BALANCE` | u104 | Caller has no governance tokens |
| `ERR-INVALID-PARAMETER` | u105 | Parameter value is out of range or malformed |
| `ERR-PROPOSAL-NOT-QUEUED` | u106 | Proposal is not in the queued stage |
| `ERR-TIMELOCK-NOT-ELAPSED` | u107 | Timelock period has not yet passed |
| `ERR-TREASURY-INSUFFICIENT` | u108 | Treasury does not hold enough STX |
| `ERR-PROPOSAL-EXPIRED` | u109 | Proposal voting window has closed |
| `ERR-ALREADY-MEMBER` | u110 | Address is already a DAO member |
| `ERR-NOT-MEMBER` | u111 | Address is not a DAO member |
| `ERR-QUORUM-NOT-MET` | u112 | Proposal did not reach quorum |
| `ERR-PROPOSAL-NOT-DRAFT` | u113 | Proposal is not in the draft stage |
| `ERR-EXECUTION-FAILED` | u114 | Proposal execution encountered an error |
| `ERR-GUARDIAN-ONLY` | u115 | Action is restricted to the guardian |
| `ERR-DELEGATE-LOOP` | u116 | Cannot delegate to yourself |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.x or later
- Node.js v18 or later
- npm v9 or later

### Clone the Repository

```bash
git clone <repository-url>
cd ProtoGov/ProtoGov_contract
```

### Install Test Dependencies

```bash
npm install
```

### Verify the Contract

```bash
clarinet check
```

### Run Tests

```bash
npm test
```

To run tests with coverage and cost analysis:

```bash
npm run test:report
```

To watch for file changes and re-run tests automatically:

```bash
npm run test:watch
```

---

## Usage Examples

The examples below use Clarity call syntax as used in the Clarinet REPL or via `clarinet console`. For JavaScript/TypeScript integration, construct transactions using `@stacks/transactions` and broadcast via the Stacks API.

### 1. Joining the DAO

Any address can join the DAO membership registry.

```clarity
(contract-call? .ProtoGov join-dao)
```

### 2. Minting Governance Tokens (Contract Owner Only)

Bootstrap initial token distribution during deployment.

```clarity
(contract-call? .ProtoGov mint-tokens u1000000 'ST1RECIPIENT...)
```

### 3. Transferring Governance Tokens

```clarity
(contract-call? .ProtoGov transfer-tokens u500000 tx-sender 'ST1RECIPIENT...)
```

### 4. Delegating Voting Power

```clarity
(contract-call? .ProtoGov delegate 'ST1DELEGATE...)
```

To reclaim voting power:

```clarity
(contract-call? .ProtoGov undelegate)
```

### 5. Depositing to the Treasury

```clarity
(contract-call? .ProtoGov deposit-treasury u10000000)
```

### 6. Creating a General Proposal

```clarity
(contract-call? .ProtoGov create-proposal
  "Adopt Community Charter"
  u"This proposal ratifies the community charter document approved in the off-chain forum vote.")
```

### 7. Creating a Treasury Spending Proposal

```clarity
(contract-call? .ProtoGov create-treasury-proposal
  "Fund Q3 Development"
  u"Allocate 5 STX to the core development team for Q3 milestones."
  'ST1RECIPIENT...
  u5000000)
```

### 8. Creating a Parameter Proposal

```clarity
(contract-call? .ProtoGov create-param-proposal
  "Increase Voting Period"
  u"Extend the voting window from 1440 to 2880 blocks to improve participation."
  "voting-period"
  u2880)
```

### 9. Casting a Vote

Vote options: `u1` = FOR, `u2` = AGAINST, `u3` = ABSTAIN.

```clarity
(contract-call? .ProtoGov cast-vote u1 u1)
```

### 10. Finalizing Voting

After the voting window closes, anyone can finalize the result.

```clarity
(contract-call? .ProtoGov finalize-voting u1)
```

### 11. Executing a Queued Proposal

After the timelock elapses, anyone can trigger execution.

```clarity
(contract-call? .ProtoGov execute-proposal u1)
```

### 12. Guardian Veto

The guardian can block a queued proposal at any time before execution.

```clarity
(contract-call? .ProtoGov veto-proposal u1)
```

---

## Contract Functions Documentation

### Public Functions

#### Membership

---

**`(join-dao)`**

Registers `tx-sender` as a DAO member. Open to any address. Fails with `ERR-ALREADY-MEMBER` if the caller is already registered.

Returns: `(ok true)`

---

**`(set-guardian (new-guardian principal))`**

Replaces the current guardian with `new-guardian`. Restricted to `CONTRACT-OWNER`.

| Parameter | Type | Description |
|-----------|------|-------------|
| `new-guardian` | `principal` | Address of the new guardian |

Returns: `(ok true)` or `ERR-NOT-AUTHORIZED`

---

#### Token Management

---

**`(mint-tokens (amount uint) (recipient principal))`**

Mints `amount` units of `gov-token` to `recipient`. Restricted to `CONTRACT-OWNER`. Amount must be greater than zero.

| Parameter | Type | Description |
|-----------|------|-------------|
| `amount` | `uint` | Number of tokens to mint |
| `recipient` | `principal` | Destination address |

Returns: `(ok true)` or `ERR-NOT-AUTHORIZED` / `ERR-INVALID-PARAMETER`

---

**`(transfer-tokens (amount uint) (sender principal) (recipient principal))`**

Transfers `amount` governance tokens from `sender` to `recipient`. Caller must be `sender`.

| Parameter | Type | Description |
|-----------|------|-------------|
| `amount` | `uint` | Token quantity to transfer |
| `sender` | `principal` | Source address (must match `tx-sender`) |
| `recipient` | `principal` | Destination address |

Returns: `(ok true)` or `ERR-NOT-AUTHORIZED` / `ERR-INVALID-PARAMETER`

---

#### Delegation

---

**`(delegate (delegate-to principal))`**

Delegates the caller's token balance as voting power to `delegate-to`. Replaces any existing delegation. Self-delegation is rejected with `ERR-DELEGATE-LOOP`.

| Parameter | Type | Description |
|-----------|------|-------------|
| `delegate-to` | `principal` | Address to receive delegated voting power |

Returns: `(ok true)` or `ERR-DELEGATE-LOOP`

---

**`(undelegate)`**

Removes the caller's existing delegation and returns voting power to the caller. Fails with `ERR-INVALID-PARAMETER` if no delegation exists.

Returns: `(ok true)` or `ERR-INVALID-PARAMETER`

---

#### Treasury

---

**`(deposit-treasury (amount uint))`**

Transfers `amount` micro-STX from `tx-sender` into the contract treasury. Updates the internal `treasury-balance` tracker.

| Parameter | Type | Description |
|-----------|------|-------------|
| `amount` | `uint` | Amount of micro-STX to deposit |

Returns: `(ok true)` or `ERR-INVALID-PARAMETER`

---

#### Proposals

---

**`(create-proposal (title string-ascii-100) (description string-utf8-500))`**

Creates a new `TYPE-GENERAL` proposal. Caller must hold at least one `gov-token`. Locks the proposal bond in the contract.

| Parameter | Type | Description |
|-----------|------|-------------|
| `title` | `(string-ascii 100)` | Short proposal title |
| `description` | `(string-utf8 500)` | Full proposal description |

Returns: `(ok proposal-id)` or `ERR-INSUFFICIENT-BALANCE`

---

**`(create-treasury-proposal (title string-ascii-100) (description string-utf8-500) (recipient principal) (amount uint))`**

Creates a `TYPE-TREASURY` proposal to disburse `amount` micro-STX to `recipient`. Enforces treasury balance and per-proposal spending cap checks at creation time.

| Parameter | Type | Description |
|-----------|------|-------------|
| `title` | `(string-ascii 100)` | Short proposal title |
| `description` | `(string-utf8 500)` | Full proposal description |
| `recipient` | `principal` | Address to receive the funds on execution |
| `amount` | `uint` | Amount of micro-STX to disburse |

Returns: `(ok proposal-id)` or `ERR-INSUFFICIENT-BALANCE` / `ERR-TREASURY-INSUFFICIENT` / `ERR-INVALID-PARAMETER`

---

**`(create-param-proposal (title string-ascii-100) (description string-utf8-500) (param-key string-ascii-50) (param-value uint))`**

Creates a `TYPE-PARAM` proposal to change a governance parameter. The `param-key` must match one of the six supported parameter names.

| Parameter | Type | Description |
|-----------|------|-------------|
| `title` | `(string-ascii 100)` | Short proposal title |
| `description` | `(string-utf8 500)` | Full proposal description |
| `param-key` | `(string-ascii 50)` | One of: `"voting-period"`, `"timelock-period"`, `"quorum-threshold"`, `"approval-threshold"`, `"proposal-bond"`, `"max-treasury-spend-pct"` |
| `param-value` | `uint` | New value for the parameter |

Returns: `(ok proposal-id)` or `ERR-INSUFFICIENT-BALANCE`

---

**`(cancel-proposal (proposal-id uint))`**

Cancels an active or draft proposal. Only the original proposer may call this. The proposal bond is refunded.

| Parameter | Type | Description |
|-----------|------|-------------|
| `proposal-id` | `uint` | ID of the proposal to cancel |

Returns: `(ok true)` or `ERR-NOT-AUTHORIZED` / `ERR-PROPOSAL-NOT-ACTIVE`

---

#### Voting

---

**`(cast-vote (proposal-id uint) (vote-option uint))`**

Casts a vote on an active proposal. Voting power is read at the time of the call based on the caller's token balance and accumulated delegated power. Each address may vote at most once per proposal.

| Parameter | Type | Description |
|-----------|------|-------------|
| `proposal-id` | `uint` | Target proposal |
| `vote-option` | `uint` | `u1` = FOR, `u2` = AGAINST, `u3` = ABSTAIN |

Returns: `(ok voting-power-used)` or `ERR-PROPOSAL-NOT-ACTIVE` / `ERR-ALREADY-VOTED` / `ERR-INSUFFICIENT-BALANCE` / `ERR-INVALID-PARAMETER`

---

#### Lifecycle Transitions

---

**`(finalize-voting (proposal-id uint))`**

Resolves a proposal after its voting window closes. If the proposal meets both quorum and approval thresholds it moves to `STAGE-QUEUED`; otherwise it moves to `STAGE-DEFEATED` and the bond is returned. Callable by anyone.

| Parameter | Type | Description |
|-----------|------|-------------|
| `proposal-id` | `uint` | ID of the proposal to finalize |

Returns: `(ok stage)` where stage is `u2` (QUEUED) or `u4` (DEFEATED)

---

**`(execute-proposal (proposal-id uint))`**

Executes a queued proposal after the timelock has elapsed. Callable by anyone. Dispatches the appropriate action based on proposal type: STX transfer for treasury proposals, parameter update for param proposals, or a no-op record for general and upgrade proposals. Refunds the proposer's bond on success.

| Parameter | Type | Description |
|-----------|------|-------------|
| `proposal-id` | `uint` | ID of the queued proposal to execute |

Returns: `(ok true)` or `ERR-PROPOSAL-NOT-QUEUED` / `ERR-TIMELOCK-NOT-ELAPSED` / `ERR-TREASURY-INSUFFICIENT`

---

**`(veto-proposal (proposal-id uint))`**

Moves a queued proposal to `STAGE-VETOED`, permanently preventing execution. Restricted to the guardian address.

| Parameter | Type | Description |
|-----------|------|-------------|
| `proposal-id` | `uint` | ID of the queued proposal to veto |

Returns: `(ok true)` or `ERR-GUARDIAN-ONLY` / `ERR-PROPOSAL-NOT-QUEUED`

---

### Read-Only Functions

| Function | Parameters | Returns | Description |
|----------|-----------|---------|-------------|
| `get-proposal` | `proposal-id uint` | `(optional proposal-tuple)` | Full proposal record |
| `get-vote` | `proposal-id uint`, `voter principal` | `(optional vote-tuple)` | Vote record for a specific voter |
| `get-voting-power-of` | `who principal` | `uint` | Effective voting power (own balance plus delegated, minus delegated away) |
| `get-token-balance` | `who principal` | `uint` | Raw `gov-token` balance |
| `get-total-supply` | none | `uint` | Total `gov-token` supply |
| `get-treasury-balance` | none | `uint` | Current tracked treasury STX balance |
| `get-governance-params` | none | `params-tuple` | All six current governance parameters |
| `get-proposal-count` | none | `uint` | Total number of proposals ever created |
| `get-member-count` | none | `uint` | Total number of registered DAO members |
| `get-member` | `who principal` | `(optional member-tuple)` | Member record including join block height and active status |
| `get-guardian` | none | `principal` | Current guardian address |
| `get-delegation` | `delegator principal` | `(optional principal)` | Current delegate of `delegator` |
| `get-delegated-power` | `who principal` | `uint` | Total voting power delegated to `who` |
| `is-proposal-active` | `proposal-id uint` | `bool` | Whether the voting window is currently open |
| `check-proposal-passes` | `proposal-id uint` | `bool` | Whether current vote tallies meet passing criteria |
| `get-disbursement` | `proposal-id uint` | `(optional disbursement-tuple)` | Treasury disbursement record for an executed treasury proposal |
| `get-voting-time-remaining` | `proposal-id uint` | `uint` | Blocks remaining in the voting window (0 if ended or not active) |
| `get-timelock-remaining` | `proposal-id uint` | `uint` | Blocks remaining in the timelock (0 if elapsed or not queued) |

---

## Deployment Guide

### Devnet (Local Development)

Devnet uses pre-funded accounts defined in `settings/Devnet.toml`. Clarinet manages a local Stacks chain automatically.

```bash
cd ProtoGov_contract
clarinet integrate
```

This starts a local devnet environment with the Stacks Explorer and API enabled. The deployer account (`ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM`) is pre-funded with 100,000,000 STX. Nine additional wallet accounts (wallet_1 through wallet_8, plus a faucet) are available for simulating multiple participants.

### Testnet

1. Open `settings/Testnet.toml` and replace the placeholder mnemonic with a funded testnet wallet mnemonic:

   ```toml
   [accounts.deployer]
   mnemonic = "your twelve or twenty-four word mnemonic phrase here"
   ```

2. Obtain testnet STX from the [Stacks Testnet Faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

3. Generate and broadcast the deployment plan:

   ```bash
   clarinet deployments generate --testnet --low-cost
   clarinet deployments apply -p deployments/default.testnet-plan.yaml
   ```

### Mainnet

1. Open `settings/Mainnet.toml` and supply a mainnet deployer mnemonic with sufficient STX for deployment fees.

   ```toml
   [accounts.deployer]
   mnemonic = "your mainnet mnemonic phrase here"
   ```

   > **Warning**: Never commit a mainnet mnemonic to version control. Use environment variable substitution or a secrets management tool.

2. Generate and review the deployment plan:

   ```bash
   clarinet deployments generate --mainnet
   ```

3. Inspect the generated plan file in `deployments/` and verify all contract addresses and fee estimates before proceeding.

4. Apply the deployment:

   ```bash
   clarinet deployments apply -p deployments/default.mainnet-plan.yaml
   ```

### Post-Deployment Bootstrap Sequence

After the contract is deployed, the owner should complete the following steps before transferring governance to the DAO:

1. **Mint initial token supply** to the deployer or a distribution contract:
   ```clarity
   (contract-call? .ProtoGov mint-tokens u10000000000 'ST1DEPLOYER-ADDRESS...)
   ```

2. **Distribute tokens** to initial stakeholders via `transfer-tokens`.

3. **Seed the treasury** with an initial STX deposit:
   ```clarity
   (contract-call? .ProtoGov deposit-treasury u100000000)
   ```

4. **Set the guardian** to a multisig or trusted security council address:
   ```clarity
   (contract-call? .ProtoGov set-guardian 'ST1GUARDIAN-ADDRESS...)
   ```

5. **Announce governance** and allow community members to join via `join-dao` and begin participating in proposals.

---

## Security Notes

### Guardian Trust Assumption

The guardian holds unilateral veto power over any queued proposal without a community vote. The guardian address should be a multisig wallet or a security council with a defined charter, not a single externally owned account. Rotation of the guardian requires `CONTRACT-OWNER` authorization, so the deployer key custody strategy must account for this ongoing requirement.

### Contract Owner Privileges

`CONTRACT-OWNER` is bound to `tx-sender` at deployment time and cannot be changed after deployment. Owner capabilities are intentionally limited to minting tokens and rotating the guardian. Deployers should treat the owner key as a bootstrap-only key and secure it with hardware wallet protection or a multisig at minimum.

### Voting Power Snapshot Absence

Voting power is read at the time `cast-vote` is called, not at proposal creation. This means token holders can acquire tokens after a proposal becomes active and vote immediately. Projects requiring snapshot-based governance (to prevent last-minute token accumulation) should extend the contract with a block-height-indexed balance map before using ProtoGov in adversarial environments.

### Treasury Spending Cap Is a Creation-Time Check

The `max-treasury-spend-pct` guard is applied when a treasury proposal is created, not at execution time. If the treasury balance decreases between proposal creation and execution, execution will still succeed as long as the current balance covers the original requested amount. Operators should monitor the treasury balance and avoid accepting treasury proposals that push the limit when the balance is expected to decrease.

### Bond Refund on Defeat

The current implementation refunds the proposal bond on defeat as well as on successful execution and cancellation. This means there is no financial cost for submitting a proposal that the community rejects. If proposal spam becomes an issue on a high-activity deployment, consider increasing `proposal-bond` via a governance parameter proposal.

### Re-entrancy Considerations

Clarity's execution model prevents re-entrancy at the language level. Each function executes atomically and there are no callbacks or cross-contract re-entry paths within ProtoGov. External calls via `governable-trait` should still be reviewed carefully when wiring up upgradeable contracts.

### Timelock Configuration

The minimum configurable timelock is 10 blocks (approximately 10 minutes on Stacks mainnet at typical block times). Setting a very short timelock significantly reduces the window for the guardian to intercept a malicious proposal. A timelock of at least 144 blocks (approximately one day) is strongly recommended for any mainnet deployment.

### Upgrade Proposals

`TYPE-UPGRADE` proposals execute as no-ops within ProtoGov itself; they are designed to be detected off-chain or by a separate orchestrator contract implementing `governable-trait`. Integrators wiring up external upgradeable contracts should carefully audit their `execute-upgrade` handler and ensure only the ProtoGov contract address can trigger it.

### Parameter Validation

All governance parameter changes applied via `apply-param-change` enforce minimum and maximum bounds. However, `proposal-bond` has no upper bound validation. A malicious `TYPE-PARAM` proposal setting `proposal-bond` to an arbitrarily large value could effectively lock out future proposal creation. Token holders should scrutinize all parameter proposals before voting.

---

## License

This project is released under the ISC License. See `ProtoGov_contract/package.json` for details.
