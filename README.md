# ChipVault

Electronic component origin and authenticity registry built on the Stacks blockchain. ChipVault creates an immutable on-chain record for every registered chip — from manufacturer to production line — enabling supply chain participants to detect and quarantine counterfeit components before they cause product failures.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Architecture](#architecture)
- [Contract Functions](#contract-functions)
  - [Manufacturer Management](#manufacturer-management)
  - [Verifier Management](#verifier-management)
  - [Chip Registration](#chip-registration)
  - [Chip Transfer](#chip-transfer)
  - [Counterfeit Flagging](#counterfeit-flagging)
  - [Verification](#verification)
  - [Read-Only Functions](#read-only-functions)
- [Error Codes](#error-codes)
- [Status Codes](#status-codes)
- [Verification Levels](#verification-levels)
- [Installation](#installation)
- [Running Tests](#running-tests)
- [Deployment](#deployment)
- [Usage Examples](#usage-examples)
- [Security Considerations](#security-considerations)
- [License](#license)

---

## Overview

Counterfeit electronic components are estimated to cost the global electronics industry tens of billions of dollars annually. Fake ICs, microcontrollers, and passive components find their way into aerospace, medical, automotive, and consumer devices — often with catastrophic consequences.

ChipVault solves this problem by anchoring component provenance to an immutable public ledger. Manufacturers register chips and production batches at the point of manufacture. Authorized verifiers — test labs, customs agencies, and quality auditors — submit inspection results on-chain. Any party in the supply chain can query a chip identifier and receive an instant authenticity signal before the part is placed on a board.

---

## Features

**Manufacturer Registry**
- Contract owner approves and manages a list of legitimate manufacturers, each identified by their Stacks principal.
- Manufacturer records include name, country of origin, and certification code.
- Deactivating a manufacturer preserves all historical records while preventing new registrations.

**Batch and Chip Registration**
- Manufacturers group chips into production batches, capturing part number, lot number, and manufacture date.
- Individual chips are registered under a batch, inheriting its lineage data.
- Batch recall blocks registration of any new chips in that production run.

**Immutable Transfer History**
- Every change of custody is written to an indexed transfer log keyed by chip ID and transfer index.
- Transfer count is stored on the chip record and incremented atomically.
- Chips cannot be transferred if they are flagged or recalled.

**Counterfeit Flagging and Recall**
- Authorized verifiers or the contract owner can flag any active chip as suspect, supplying a free-text reason.
- The contract owner can recall an entire batch or an individual chip.
- Flags can be cleared by the contract owner after investigation confirms authenticity.
- Batch-level flagged-count is maintained automatically as chips are flagged and cleared.

**Verification System**
- Authorized verifiers (labs, customs bodies, auditors) submit pass/fail results at two levels: Basic and Full.
- Passing Full verification upgrades the chip's on-chain verification level.
- A failed verification automatically flags the chip as suspect, triggering quarantine in downstream systems.
- Per-chip and per-verifier counters track verification activity across the platform.

**Pre-Production Safety Check**
- A single read-only call (`pre-production-check`) returns a consolidated tuple covering status, flag reason, verification level, manufacturer, part number, and transfer count — designed for line-side MES or ERP integration.

**Platform Statistics**
- Global counters for total chips registered, chips flagged, transfers recorded, manufacturers, and verifiers are available through a single read-only call.

---

## Architecture

```
CONTRACT-OWNER
    |
    |-- register-manufacturer  --> manufacturers map
    |-- add-verifier           --> verifiers map
    |-- recall-batch           --> batches map
    |-- recall-chip            --> chips map
    |-- clear-flag             --> chips map
    |
MANUFACTURER (active)
    |
    |-- register-batch         --> batches map
    |-- register-chip          --> chips map
    |-- transfer-chip          --> transfer-history map
    |-- consume-chip           --> chips map
    |
VERIFIER (active)
    |
    |-- verify-chip            --> chip-verifications map, chips map
    |-- flag-chip              --> chips map, batches map
```

Data is stored across six maps and five global data variables:

| Map | Key | Description |
|-----|-----|-------------|
| `manufacturers` | `principal` | Approved manufacturer records |
| `chips` | `chip-id` | Core chip record with status and ownership |
| `batches` | `batch-id` | Production batch metadata |
| `transfer-history` | `chip-id` + `index` | Indexed custody transfer log |
| `verifiers` | `principal` | Authorized verifier records |
| `chip-verifications` | `chip-id` + `index` | Indexed verification results |
| `chip-verification-count` | `chip-id` | Per-chip verification counter |

---

## Contract Functions

### Manufacturer Management

---

#### `register-manufacturer`

Registers a new approved manufacturer in the registry.

**Authorization:** Contract owner only.

| Parameter | Type | Description |
|-----------|------|-------------|
| `manufacturer-id` | `principal` | Stacks address of the manufacturer |
| `name` | `string-ascii 64` | Human-readable manufacturer name |
| `country` | `string-ascii 32` | Country of incorporation or operation |
| `certification-code` | `string-ascii 32` | External certification or accreditation code |

**Returns:** `(ok principal)` — the registered manufacturer principal on success.

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-MANUFACTURER-EXISTS`, `ERR-INVALID-INPUT`

---

#### `deactivate-manufacturer`

Marks a manufacturer as inactive. Existing chip and batch records are preserved. The manufacturer can no longer register new batches or chips.

**Authorization:** Contract owner only.

| Parameter | Type | Description |
|-----------|------|-------------|
| `manufacturer-id` | `principal` | Stacks address of the manufacturer to deactivate |

**Returns:** `(ok true)`

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-MANUFACTURER-NOT-FOUND`

---

### Verifier Management

---

#### `add-verifier`

Authorizes a new verifier to submit verification results and flag chips.

**Authorization:** Contract owner only.

| Parameter | Type | Description |
|-----------|------|-------------|
| `verifier` | `principal` | Stacks address of the verifier |
| `name` | `string-ascii 64` | Human-readable verifier name |

**Returns:** `(ok true)`

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-ALREADY-VERIFIED`, `ERR-INVALID-INPUT`

---

#### `remove-verifier`

Deactivates a verifier, revoking their ability to submit results or flag chips. Historical records attributed to this verifier are preserved.

**Authorization:** Contract owner only.

| Parameter | Type | Description |
|-----------|------|-------------|
| `verifier` | `principal` | Stacks address of the verifier to remove |

**Returns:** `(ok true)`

**Errors:** `ERR-NOT-AUTHORIZED`

---

### Chip Registration

---

#### `register-batch`

Registers a production batch. All chips in the same production run should share a batch ID. A batch must exist before individual chips can be registered under it.

**Authorization:** Active manufacturers only.

| Parameter | Type | Description |
|-----------|------|-------------|
| `batch-id` | `string-ascii 32` | Unique identifier for this production batch |
| `part-number` | `string-ascii 32` | Manufacturer part number |
| `lot-number` | `string-ascii 32` | Lot or wafer number from production records |
| `manufacture-date` | `uint` | Unix timestamp of manufacture date |

**Returns:** `(ok batch-id)`

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-ALREADY-REGISTERED`, `ERR-INVALID-INPUT`

---

#### `register-chip`

Registers an individual chip under an existing batch. The calling manufacturer must be the same principal that registered the batch.

**Authorization:** Active manufacturers only. Manufacturer must own the batch.

| Parameter | Type | Description |
|-----------|------|-------------|
| `chip-id` | `string-ascii 64` | Unique chip identifier (serial number, UUID, or hash) |
| `batch-id` | `string-ascii 32` | Batch this chip belongs to |
| `part-number` | `string-ascii 32` | Part number (may differ from batch if rework applies) |
| `lot-number` | `string-ascii 32` | Lot number |
| `manufacture-date` | `uint` | Unix timestamp of manufacture date |

**Returns:** `(ok chip-id)`

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-BATCH-NOT-FOUND`, `ERR-ALREADY-REGISTERED`, `ERR-INVALID-INPUT`, `ERR-CHIP-FLAGGED` (if batch is recalled)

---

### Chip Transfer

---

#### `transfer-chip`

Transfers custody of a chip from the current owner to a new principal. Records the event in the indexed transfer history.

**Authorization:** Current chip owner only.

| Parameter | Type | Description |
|-----------|------|-------------|
| `chip-id` | `string-ascii 64` | Chip to transfer |
| `new-owner` | `principal` | Stacks address of the new owner |
| `note` | `string-ascii 128` | Free-text note describing the transfer (e.g., PO number, shipment ID) |

**Returns:** `(ok true)`

**Errors:** `ERR-CHIP-NOT-FOUND`, `ERR-NOT-CURRENT-OWNER`, `ERR-CHIP-FLAGGED` (status is not active)

---

#### `consume-chip`

Marks a chip as consumed, indicating it has been installed into a finished product and is at end of life. Records a final custody event. A consumed chip cannot be transferred, flagged, or recalled.

**Authorization:** Current chip owner only.

| Parameter | Type | Description |
|-----------|------|-------------|
| `chip-id` | `string-ascii 64` | Chip to mark as consumed |
| `note` | `string-ascii 128` | Free-text note (e.g., work order or product serial number) |

**Returns:** `(ok true)`

**Errors:** `ERR-CHIP-NOT-FOUND`, `ERR-NOT-CURRENT-OWNER`, `ERR-CHIP-FLAGGED` (status is not active)

---

### Counterfeit Flagging

---

#### `flag-chip`

Flags a chip as potentially counterfeit or suspect. Increments the batch flagged-count if the chip was previously active.

**Authorization:** Active verifiers or contract owner.

| Parameter | Type | Description |
|-----------|------|-------------|
| `chip-id` | `string-ascii 64` | Chip to flag |
| `reason` | `string-ascii 128` | Human-readable reason for flagging |

**Returns:** `(ok true)`

**Errors:** `ERR-CHIP-NOT-FOUND`, `ERR-NOT-AUTHORIZED`, `ERR-INVALID-STATUS` (already recalled or consumed), `ERR-INVALID-INPUT`, `ERR-BATCH-NOT-FOUND`

---

#### `recall-batch`

Sets the recall flag on an entire batch. No new chips can be registered under a recalled batch. Existing chips in the batch are not automatically updated — use `recall-chip` for individual chips.

**Authorization:** Contract owner only.

| Parameter | Type | Description |
|-----------|------|-------------|
| `batch-id` | `string-ascii 32` | Batch to recall |

**Returns:** `(ok true)`

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-BATCH-NOT-FOUND`

---

#### `recall-chip`

Sets a chip's status to `STATUS-RECALLED` with a mandatory reason. Recalled chips cannot be transferred, consumed, or flagged again.

**Authorization:** Contract owner only.

| Parameter | Type | Description |
|-----------|------|-------------|
| `chip-id` | `string-ascii 64` | Chip to recall |
| `reason` | `string-ascii 128` | Reason for recall |

**Returns:** `(ok true)`

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-CHIP-NOT-FOUND`, `ERR-INVALID-STATUS` (consumed chips cannot be recalled)

---

#### `clear-flag`

Clears a counterfeit flag after investigation confirms the chip is authentic. Restores the chip to `STATUS-ACTIVE` and decrements the batch flagged-count.

**Authorization:** Contract owner only.

| Parameter | Type | Description |
|-----------|------|-------------|
| `chip-id` | `string-ascii 64` | Chip to clear |

**Returns:** `(ok true)`

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-CHIP-NOT-FOUND`, `ERR-INVALID-STATUS` (chip must be flagged), `ERR-BATCH-NOT-FOUND`

---

### Verification

---

#### `verify-chip`

Submits a verification result for a chip. On a passing Full verification the chip's on-chain verification level is upgraded to `VERIFY-FULL`. A failing result at any level automatically flags the chip as suspect with the reason "Failed verification check".

**Authorization:** Active verifiers only.

| Parameter | Type | Description |
|-----------|------|-------------|
| `chip-id` | `string-ascii 64` | Chip being verified |
| `result` | `bool` | `true` for pass, `false` for fail |
| `level` | `uint` | Verification level: `u1` (Basic) or `u2` (Full) |
| `notes` | `string-ascii 256` | Detailed notes from the inspection |

**Returns:** `(ok true)`

**Errors:** `ERR-CHIP-NOT-FOUND`, `ERR-NOT-AUTHORIZED`, `ERR-INVALID-INPUT`

Verification level upgrade rules:

- Pass at `VERIFY-FULL` (u2): chip level set to `VERIFY-FULL`.
- Pass at `VERIFY-BASIC` (u1) when chip level is `VERIFY-NONE`: chip level set to `VERIFY-BASIC`.
- Fail at any level: chip is automatically flagged; level is unchanged.

---

### Read-Only Functions

---

#### `get-chip`

Returns the full chip record tuple or `none` if the chip does not exist.

| Parameter | Type |
|-----------|------|
| `chip-id` | `string-ascii 64` |

**Returns:** `(optional { batch-id, manufacturer, part-number, lot-number, manufacture-date, registered-at, current-owner, status, verification-level, flagged-by, flag-reason, flagged-at, transfer-count })`

---

#### `get-chip-status`

Returns the numeric status code for a chip.

| Parameter | Type |
|-----------|------|
| `chip-id` | `string-ascii 64` |

**Returns:** `(ok uint)` or `ERR-CHIP-NOT-FOUND`

---

#### `is-chip-authentic`

Returns `true` when the chip is `STATUS-ACTIVE` and has a verification level above `VERIFY-NONE`. Designed for quick authenticity checks.

| Parameter | Type |
|-----------|------|
| `chip-id` | `string-ascii 64` |

**Returns:** `(ok bool)` or `ERR-CHIP-NOT-FOUND`

---

#### `is-chip-suspect`

Returns `true` when the chip status is `STATUS-FLAGGED` or `STATUS-RECALLED`.

| Parameter | Type |
|-----------|------|
| `chip-id` | `string-ascii 64` |

**Returns:** `(ok bool)` or `ERR-CHIP-NOT-FOUND`

---

#### `get-manufacturer`

Returns the full manufacturer record or `none`.

| Parameter | Type |
|-----------|------|
| `manufacturer-id` | `principal` |

**Returns:** `(optional { name, country, certification-code, registered-at, is-active, total-chips-registered })`

---

#### `get-batch`

Returns the full batch record or `none`.

| Parameter | Type |
|-----------|------|
| `batch-id` | `string-ascii 32` |

**Returns:** `(optional { manufacturer, part-number, lot-number, manufacture-date, registered-at, chip-count, flagged-count, is-recalled })`

---

#### `get-transfer`

Returns a single transfer record by chip ID and sequential index.

| Parameter | Type |
|-----------|------|
| `chip-id` | `string-ascii 64` |
| `index` | `uint` |

**Returns:** `(optional { from, to, transferred-at, note })`

---

#### `get-verification`

Returns a single verification record by chip ID and sequential index.

| Parameter | Type |
|-----------|------|
| `chip-id` | `string-ascii 64` |
| `index` | `uint` |

**Returns:** `(optional { verifier, result, verification-level, notes, verified-at })`

---

#### `get-chip-verification-count`

Returns the total number of verification records on file for a chip.

| Parameter | Type |
|-----------|------|
| `chip-id` | `string-ascii 64` |

**Returns:** `(ok uint)` or `ERR-CHIP-NOT-FOUND`

---

#### `get-verifier`

Returns the full verifier record or `none`.

| Parameter | Type |
|-----------|------|
| `verifier` | `principal` |

**Returns:** `(optional { name, authorized-by, authorized-at, is-active, verifications-performed })`

---

#### `get-platform-stats`

Returns a snapshot of global platform counters.

**Returns:**

```
{
  total-chips: uint,
  total-flagged: uint,
  total-transfers: uint,
  total-manufacturers: uint,
  total-verifiers: uint,
  current-block: uint
}
```

---

#### `pre-production-check`

Returns a consolidated safety summary tuple optimized for line-side lookup at a manufacturing execution system (MES) or ERP integration point.

| Parameter | Type |
|-----------|------|
| `chip-id` | `string-ascii 64` |

**Returns:**

```
(ok {
  chip-id: string-ascii 64,
  status: uint,
  is-flagged: bool,
  verification-level: uint,
  manufacturer: principal,
  part-number: string-ascii 32,
  lot-number: string-ascii 32,
  transfer-count: uint,
  flag-reason: (optional string-ascii 128)
})
```

or `ERR-CHIP-NOT-FOUND`

---

## Error Codes

| Code | Constant | Description |
|------|----------|-------------|
| u100 | `ERR-NOT-AUTHORIZED` | Caller does not have permission for this action |
| u101 | `ERR-ALREADY-REGISTERED` | Chip or batch ID already exists in the registry |
| u102 | `ERR-CHIP-NOT-FOUND` | No chip record found for the given chip ID |
| u103 | `ERR-INVALID-STATUS` | The chip's current status prevents this operation |
| u104 | `ERR-MANUFACTURER-EXISTS` | Manufacturer is already registered |
| u105 | `ERR-MANUFACTURER-NOT-FOUND` | No manufacturer record found for the given principal |
| u106 | `ERR-ALREADY-VERIFIED` | Verifier principal is already registered |
| u107 | `ERR-CHIP-FLAGGED` | Operation blocked because chip is flagged, recalled, or batch is recalled |
| u108 | `ERR-INVALID-INPUT` | A required string parameter is empty or a value is out of range |
| u109 | `ERR-TRANSFER-NOT-FOUND` | No transfer record at the given chip ID and index |
| u110 | `ERR-NOT-CURRENT-OWNER` | Caller is not the current owner of the chip |
| u111 | `ERR-BATCH-NOT-FOUND` | No batch record found for the given batch ID |

---

## Status Codes

| Value | Constant | Description |
|-------|----------|-------------|
| u1 | `STATUS-ACTIVE` | Chip is in the supply chain and eligible for transfer or verification |
| u2 | `STATUS-FLAGGED` | Chip has been flagged as suspect by a verifier or the contract owner |
| u3 | `STATUS-RECALLED` | Chip has been formally recalled by the contract owner |
| u4 | `STATUS-CONSUMED` | Chip has been installed in a product and is at end of life |

---

## Verification Levels

| Value | Constant | Description |
|-------|----------|-------------|
| u0 | `VERIFY-NONE` | No verification has been performed |
| u1 | `VERIFY-BASIC` | Basic visual or electrical continuity check passed |
| u2 | `VERIFY-FULL` | Full parametric, x-ray, or decapsulation inspection passed |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0 or later
- [Node.js](https://nodejs.org) v18 or later (for JavaScript integration tests)
- A Stacks wallet with STX for mainnet or testnet deployments

### Install Clarinet

**macOS**

```bash
brew install clarinet
```

**Linux / Windows (via cargo)**

```bash
cargo install clarinet
```

**Verify the installation**

```bash
clarinet --version
```

### Clone the Repository

```bash
git clone https://github.com/your-org/chipvault.git
cd chipvault
```

### Initialize the Clarinet Project

If you are starting from scratch rather than cloning an existing project:

```bash
clarinet new chipvault
cd chipvault
```

Place the contract file at:

```
contracts/chip-vault.clar
```

Register the contract in `Clarinet.toml`:

```toml
[contracts.chip-vault]
path = "contracts/chip-vault.clar"
clarity_version = 3
epoch = "3.1"
```

---

## Running Tests

### Check Contract Syntax

```bash
clarinet check
```

### Launch the Interactive Console

```bash
clarinet console
```

Example session inside the console:

```clarity
;; Register a manufacturer (tx-sender is CONTRACT-OWNER by default in console)
(contract-call? .chip-vault register-manufacturer
  'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM
  "Acme Semiconductor"
  "Taiwan"
  "ISO-9001-2024"
)

;; Register a batch as the manufacturer
::set_tx_sender ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM
(contract-call? .chip-vault register-batch
  "BATCH-2024-001"
  "ATmega328P"
  "LOT-A4"
  u1700000000
)

;; Register a chip
(contract-call? .chip-vault register-chip
  "SN-0001-DEADBEEF"
  "BATCH-2024-001"
  "ATmega328P"
  "LOT-A4"
  u1700000000
)

;; Pre-production check
(contract-call? .chip-vault pre-production-check "SN-0001-DEADBEEF")
```

### Run Automated Tests

```bash
clarinet test
```

To run a specific test file:

```bash
clarinet test tests/chip-vault_test.ts
```

---

## Deployment

### Testnet Deployment

1. Configure your deployer wallet in `settings/Testnet.toml`:

```toml
[accounts.deployer]
mnemonic = "your twenty four word mnemonic phrase here"
```

2. Deploy to testnet:

```bash
clarinet deployments apply --testnet
```

3. Confirm deployment using the Stacks Explorer at `https://explorer.hiro.so` and search for your deployer address.

### Mainnet Deployment

1. Configure your deployer wallet in `settings/Mainnet.toml`:

```toml
[accounts.deployer]
mnemonic = "your twenty four word mnemonic phrase here"
```

2. Review the deployment plan before applying:

```bash
clarinet deployments generate --mainnet --low-cost
```

3. Apply the deployment:

```bash
clarinet deployments apply --mainnet
```

4. Record the deployed contract address. All calls to ChipVault functions will use this address as the contract identifier.

> **Important:** The `tx-sender` at the time of deployment becomes `CONTRACT-OWNER` and is the only principal that can register manufacturers, manage verifiers, recall batches and chips, and clear flags. Use a secure, multi-sig-controlled principal for production deployments.

---

## Usage Examples

### Onboard a Manufacturer and Register Components

```clarity
;; Step 1: Contract owner registers the manufacturer
(contract-call? .chip-vault register-manufacturer
  'MANUFACTURER_PRINCIPAL
  "GlobalLogic Chips"
  "South Korea"
  "IATF-16949"
)

;; Step 2: Manufacturer registers a batch
(contract-call? .chip-vault register-batch
  "GL-2025-Q1-0042"
  "STM32F4"
  "LOT-KR-0042"
  u1741910400
)

;; Step 3: Manufacturer registers individual chips in the batch
(contract-call? .chip-vault register-chip
  "GL-STM32F4-000001"
  "GL-2025-Q1-0042"
  "STM32F4"
  "LOT-KR-0042"
  u1741910400
)
```

### Transfer a Chip Through the Supply Chain

```clarity
;; Manufacturer ships to distributor
(contract-call? .chip-vault transfer-chip
  "GL-STM32F4-000001"
  'DISTRIBUTOR_PRINCIPAL
  "PO-20250310-7890"
)

;; Distributor ships to contract manufacturer
(contract-call? .chip-vault transfer-chip
  "GL-STM32F4-000001"
  'CONTRACT_MANUFACTURER_PRINCIPAL
  "SO-88231"
)
```

### Verify and Check a Chip Before Assembly

```clarity
;; Authorized lab submits full verification result
(contract-call? .chip-vault verify-chip
  "GL-STM32F4-000001"
  true
  u2
  "Decapsulation confirmed die markings match datasheet rev G. No evidence of remarking."
)

;; MES queries authenticity before pick-and-place
(contract-call? .chip-vault pre-production-check "GL-STM32F4-000001")
```

### Flag and Clear a Suspect Component

```clarity
;; Verifier flags a chip found with mismatched die
(contract-call? .chip-vault flag-chip
  "GL-STM32F4-000099"
  "Die markings inconsistent with authentic STM32F4. Suspected re-mark."
)

;; After further investigation proves authenticity, owner clears the flag
(contract-call? .chip-vault clear-flag "GL-STM32F4-000099")
```

### Recall an Entire Batch

```clarity
;; Owner recalls a batch after discovery of systemic issue
(contract-call? .chip-vault recall-batch "GL-2025-Q1-0042")
```

---

## Security Considerations

**Contract Owner Key Management**
The `CONTRACT-OWNER` principal is captured at deployment time as `tx-sender`. This key controls manufacturer onboarding, verifier authorization, recalls, and flag clearing. Compromise of this key would allow an attacker to suppress legitimate flags or authorize fraudulent manufacturers. Use a hardware wallet or multi-sig arrangement for the deployer key.

**Chip ID Uniqueness**
Chip IDs are caller-supplied strings. Manufacturers are responsible for generating globally unique identifiers. Consider using a combination of manufacturer code, part number, and a cryptographically random serial number to minimize collision risk.

**No On-Chain Chip Data Validation**
The contract does not verify that a part number or lot number matches any external standard. Data quality depends on the integrity of registered manufacturers. Off-chain processes should cross-reference manufacturer submissions against purchase orders and shipping records.

**Verifier Trust**
Authorized verifiers can flag chips, which has immediate supply chain impact. The contract owner should only authorize verifiers with established accreditation and operational security controls.

**Immutability of Transfer History**
Transfer records are append-only. There is no function to delete or overwrite a transfer entry. This is by design to preserve chain-of-custody integrity.

**Read-Only Functions Are Free**
All `define-read-only` functions can be called without broadcasting a transaction, making line-side lookups fast and costless.

---

## License

MIT License. See `LICENSE` for full text.