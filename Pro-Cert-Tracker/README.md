# Professional License Registry

A smart contract for managing professional licenses on the Stacks blockchain. It provides a complete lifecycle management system for licenses, including issuance, renewal, suspension, reinstatement, and revocation, with role-based access control and on-chain audit history.

---

## Table of Contents

- [Overview](#overview)
- [Contract Architecture](#contract-architecture)
- [Constants and Configuration](#constants-and-configuration)
- [Roles](#roles)
- [Data Structures](#data-structures)
- [Functions](#functions)
  - [Admin Functions](#admin-functions)
  - [Issuer Management](#issuer-management)
  - [License Issuance](#license-issuance)
  - [License Management](#license-management)
  - [Fee Withdrawal](#fee-withdrawal)
  - [Read-Only Functions](#read-only-functions)
- [Error Codes](#error-codes)
- [License Status Reference](#license-status-reference)
- [Fee Structure](#fee-structure)
- [Usage Workflow](#usage-workflow)

---

## Overview

The Professional License Registry contract enables authorized issuers to issue verifiable professional licenses on-chain. Each license is tied to a holder, tracked by a unique license number, and carries an expiry block height. Administrators can suspend or revoke licenses when necessary, and issuers can renew licenses within a defined renewal window. All actions are logged to an immutable on-chain history per license.

---

## Contract Architecture

The contract is built around three principal roles: the contract owner, admins, and registered issuers. Licenses are stored in maps keyed by an auto-incrementing ID and can also be looked up by license number or holder address. Every state-changing action on a license appends an entry to that license's history log.

---

## Constants and Configuration

| Constant | Value | Description |
|---|---|---|
| `LICENSE-FEE` | 1,000,000 micro-STX | Fee paid by the issuer when issuing a new license |
| `RENEWAL-FEE` | 500,000 micro-STX | Fee paid by the issuer when renewing a license |
| `RENEWAL-WINDOW` | 144 blocks | Blocks after expiry within which renewal is still permitted |
| `MAX-LICENSE-ID` | 1,000,000 | Maximum number of licenses the contract will track |
| `MAX-ISSUER-ID` | 1,000,000 | Maximum number of issuers the contract will track |

---

## Roles

**Contract Owner**
The deploying principal. Has all admin capabilities plus exclusive rights to withdraw fees, remove admins, and register issuers on behalf of other addresses.

**Admins**
Principals granted elevated access by the contract owner or another admin. Can suspend, reinstate, revoke licenses, manage issuers, and add new admins.

**Issuers**
Registered and active principals authorized to issue and renew licenses. Must pay the applicable fee in STX at the time of each operation.

**Holders**
Any principal that holds one or more licenses. Can update the metadata URL of their own licenses.

---

## Data Structures

### License Record

Each license stores the following fields:

| Field | Type | Description |
|---|---|---|
| `holder` | principal | Address of the license holder |
| `issuer-id` | uint | ID of the issuer who issued the license |
| `profession` | string-ascii 64 | Profession category the license applies to |
| `license-number` | string-ascii 32 | Unique human-readable license identifier |
| `issue-block` | uint | Block height at which the license was issued |
| `expiry-block` | uint | Block height at which the license expires |
| `status` | uint | Current status code (see License Status Reference) |
| `metadata-url` | string-ascii 256 | URL pointing to off-chain license metadata |
| `renewal-count` | uint | Number of times the license has been renewed |
| `last-updated` | uint | Block height of the most recent state change |

### Issuer Record

| Field | Type | Description |
|---|---|---|
| `issuer-address` | principal | On-chain address of the issuer |
| `name` | string-ascii 64 | Display name of the issuing organization or individual |
| `profession` | string-ascii 64 | Profession category the issuer is authorized for |
| `is-active` | bool | Whether the issuer is currently active |
| `licenses-issued` | uint | Total number of licenses issued by this issuer |
| `registered-at` | uint | Block height at which the issuer was registered |

### History Entry

Each action on a license is logged with:

| Field | Type | Description |
|---|---|---|
| `action` | string-ascii 32 | Action type (e.g., ISSUED, RENEWED, SUSPENDED) |
| `performed-by` | principal | The caller who performed the action |
| `block-height` | uint | Block at which the action occurred |
| `notes` | string-ascii 128 | Reason or notes associated with the action |

---

## Functions

### Admin Functions

#### `add-admin`
```
(add-admin (new-admin principal)) -> (ok true)
```
Grants admin privileges to a principal. Callable by any existing admin. The contract owner cannot be added as an admin (they are already one by definition).

#### `remove-admin`
```
(remove-admin (admin principal)) -> (ok true)
```
Revokes admin privileges from a principal. Callable by the contract owner only.

---

### Issuer Management

#### `register-issuer`
```
(register-issuer (name string-ascii 64) (profession string-ascii 64)) -> (ok uint)
```
Registers the calling admin as an issuer. Returns the new issuer ID. The caller must be an admin and must not already be registered as an issuer.

#### `register-issuer-for`
```
(register-issuer-for (issuer-address principal) (name string-ascii 64) (profession string-ascii 64)) -> (ok uint)
```
Registers a specified address as an issuer. Callable by the contract owner only. The target address must not already be registered.

#### `deactivate-issuer`
```
(deactivate-issuer (issuer-id uint)) -> (ok true)
```
Marks an issuer as inactive, preventing them from issuing or renewing licenses. Callable by any admin.

#### `reactivate-issuer`
```
(reactivate-issuer (issuer-id uint)) -> (ok true)
```
Restores an inactive issuer to active status. Callable by any admin.

---

### License Issuance

#### `issue-license`
```
(issue-license
  (holder principal)
  (profession string-ascii 64)
  (license-number string-ascii 32)
  (validity-blocks uint)
  (metadata-url string-ascii 256)
) -> (ok uint)
```
Issues a new license to a holder. The caller must be an active issuer and will pay the `LICENSE-FEE` in STX. The `validity-blocks` parameter determines how many blocks from the current height the license will remain valid. Returns the new license ID.

Requirements:
- Caller must be an active issuer
- `license-number` must be globally unique
- All string parameters must be non-empty
- `validity-blocks` must be greater than zero

---

### License Management

#### `renew-license`
```
(renew-license (license-id uint) (extension-blocks uint)) -> (ok uint)
```
Extends an existing license by `extension-blocks` blocks. The caller must be an active issuer and pays the `RENEWAL-FEE`. Renewal is permitted if the current block is within the `RENEWAL-WINDOW` after the expiry block. Returns the new expiry block height.

#### `suspend-license`
```
(suspend-license (license-id uint) (reason string-ascii 128)) -> (ok true)
```
Suspends an active license. The license must currently be in the active state. Callable by any admin. Requires a non-empty reason string, which is logged to history.

#### `reinstate-license`
```
(reinstate-license (license-id uint) (notes string-ascii 128)) -> (ok true)
```
Reinstates a suspended license, returning it to active status. The license must not have expired. Callable by any admin.

#### `revoke-license`
```
(revoke-license (license-id uint) (reason string-ascii 128)) -> (ok true)
```
Permanently revokes a license. A revoked license cannot be renewed or reinstated. Callable by any admin. Requires a non-empty reason string.

#### `update-metadata`
```
(update-metadata (license-id uint) (new-url string-ascii 256)) -> (ok true)
```
Updates the metadata URL for a license. Callable by the license holder, any admin, or any active issuer. Cannot be called on a revoked license.

#### `mark-expired`
```
(mark-expired (license-id uint)) -> (ok true)
```
Marks an active license as expired once its expiry block has passed. Callable by anyone. This is a convenience function to sync on-chain status with the passage of blocks.

---

### Fee Withdrawal

#### `withdraw-fees`
```
(withdraw-fees (amount uint) (recipient principal)) -> (ok true)
```
Transfers collected STX fees from the contract to a specified recipient. Callable by the contract owner only.

---

### Read-Only Functions

| Function | Description |
|---|---|
| `get-license (license-id uint)` | Returns the full license record for a given ID |
| `get-license-by-number (license-number string-ascii 32)` | Returns the license record matching the given license number |
| `get-license-status (license-id uint)` | Returns the current status, resolving active-but-expired licenses to the expired status code |
| `verify-license (license-id uint)` | Returns true if the license is active and not expired |
| `verify-by-number (license-number string-ascii 32)` | Returns true if the license identified by number is active and not expired |
| `get-holder-licenses (holder principal)` | Returns the list of license IDs held by a given principal |
| `get-issuer (issuer-id uint)` | Returns the issuer record for a given ID |
| `get-issuer-by-address (issuer-address principal)` | Returns the issuer record for a given address |
| `get-license-history-entry (license-id uint) (entry uint)` | Returns a specific history log entry for a license |
| `get-license-history-count (license-id uint)` | Returns the total number of history entries for a license |
| `get-total-licenses` | Returns the total number of licenses ever issued |
| `get-total-issuers` | Returns the total number of registered issuers |
| `get-total-fees-collected` | Returns the cumulative STX fees collected |
| `get-contract-balance` | Returns the current STX balance held by the contract |
| `is-license-near-expiry (license-id uint) (warning-blocks uint)` | Returns true if the license is active and will expire within the given block window |
| `get-blocks-until-expiry (license-id uint)` | Returns the number of blocks remaining until expiry, or zero if already expired |
| `check-admin (address principal)` | Returns true if the given address has admin privileges |
| `check-issuer (address principal)` | Returns true if the given address is an active issuer |
| `get-license-fee` | Returns the current license issuance fee in micro-STX |
| `get-renewal-fee` | Returns the current license renewal fee in micro-STX |

---

## Error Codes

| Code | Constant | Description |
|---|---|---|
| u100 | ERR-NOT-AUTHORIZED | Caller does not have the required role |
| u101 | ERR-LICENSE-NOT-FOUND | No license exists with the given ID, or status mismatch |
| u102 | ERR-LICENSE-ALREADY-EXISTS | A license with the given license number already exists |
| u103 | ERR-LICENSE-EXPIRED | The license has expired and the action is not permitted |
| u104 | ERR-LICENSE-SUSPENDED | The license is suspended and the action is not permitted |
| u105 | ERR-LICENSE-REVOKED | The license has been revoked and cannot be modified |
| u106 | ERR-INVALID-EXPIRY | The provided validity or extension block count is invalid |
| u107 | ERR-INVALID-INPUT | A required parameter is missing, empty, or out of allowed range |
| u108 | ERR-ISSUER-NOT-FOUND | No issuer record exists for the given ID |
| u109 | ERR-ISSUER-ALREADY-EXISTS | The address is already registered as an issuer |
| u110 | ERR-NOT-ISSUER | Caller is not a registered and active issuer |
| u111 | ERR-RENEWAL-NOT-DUE | The license is outside the allowable renewal window |
| u112 | ERR-INVALID-FEE | The withdrawal amount is zero or invalid |
| u113 | ERR-TRANSFER-FAILED | The STX transfer did not succeed |

---

## License Status Reference

| Code | Constant | Description |
|---|---|---|
| u1 | STATUS-ACTIVE | License is valid and in good standing |
| u2 | STATUS-SUSPENDED | License has been temporarily suspended by an admin |
| u3 | STATUS-REVOKED | License has been permanently revoked |
| u4 | STATUS-EXPIRED | License has passed its expiry block and is no longer valid |

---

## Fee Structure

Fees are collected in STX and held by the contract until the owner withdraws them.

- Issuing a new license costs 1,000,000 micro-STX (1 STX), paid by the issuer.
- Renewing an existing license costs 500,000 micro-STX (0.5 STX), paid by the issuer.

Fees accumulate in the contract balance and can be tracked via `get-total-fees-collected` and `get-contract-balance`. Only the contract owner can withdraw collected fees using `withdraw-fees`.

---