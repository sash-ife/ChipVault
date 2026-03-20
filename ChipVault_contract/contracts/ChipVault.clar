;; ChipVault - Electronic Component Origin and Authenticity Registry
;; Flags counterfeits before they hit a production line
;; Version: 1.0.0

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED        (err u100))
(define-constant ERR-ALREADY-REGISTERED   (err u101))
(define-constant ERR-CHIP-NOT-FOUND       (err u102))
(define-constant ERR-INVALID-STATUS       (err u103))
(define-constant ERR-MANUFACTURER-EXISTS  (err u104))
(define-constant ERR-MANUFACTURER-NOT-FOUND (err u105))
(define-constant ERR-ALREADY-VERIFIED     (err u106))
(define-constant ERR-CHIP-FLAGGED         (err u107))
(define-constant ERR-INVALID-INPUT        (err u108))
(define-constant ERR-TRANSFER-NOT-FOUND   (err u109))
(define-constant ERR-NOT-CURRENT-OWNER    (err u110))
(define-constant ERR-BATCH-NOT-FOUND      (err u111))

;; Chip status values
(define-constant STATUS-ACTIVE     u1)
(define-constant STATUS-FLAGGED    u2)
(define-constant STATUS-RECALLED   u3)
(define-constant STATUS-CONSUMED   u4)

;; Verification levels
(define-constant VERIFY-NONE       u0)
(define-constant VERIFY-BASIC      u1)
(define-constant VERIFY-FULL       u2)

;; ============================================================
;; DATA MAPS AND VARS
;; ============================================================

;; Registry of approved manufacturers
(define-map manufacturers
  { manufacturer-id: principal }
  {
    name: (string-ascii 64),
    country: (string-ascii 32),
    certification-code: (string-ascii 32),
    registered-at: uint,
    is-active: bool,
    total-chips-registered: uint
  }
)

;; Core chip record
(define-map chips
  { chip-id: (string-ascii 64) }
  {
    batch-id: (string-ascii 32),
    manufacturer: principal,
    part-number: (string-ascii 32),
    lot-number: (string-ascii 32),
    manufacture-date: uint,           ;; unix timestamp as uint
    registered-at: uint,              ;; stacks block height
    current-owner: principal,
    status: uint,
    verification-level: uint,
    flagged-by: (optional principal),
    flag-reason: (optional (string-ascii 128)),
    flagged-at: (optional uint),
    transfer-count: uint
  }
)

;; Batch registry - a batch groups multiple chips from the same production run
(define-map batches
  { batch-id: (string-ascii 32) }
  {
    manufacturer: principal,
    part-number: (string-ascii 32),
    lot-number: (string-ascii 32),
    manufacture-date: uint,
    registered-at: uint,
    chip-count: uint,
    flagged-count: uint,
    is-recalled: bool
  }
)

;; Transfer history keyed by chip-id + transfer index
(define-map transfer-history
  { chip-id: (string-ascii 64), index: uint }
  {
    from: principal,
    to: principal,
    transferred-at: uint,
    note: (string-ascii 128)
  }
)

;; Authorized verifiers (labs, auditors, customs agencies)
(define-map verifiers
  { verifier: principal }
  {
    name: (string-ascii 64),
    authorized-by: principal,
    authorized-at: uint,
    is-active: bool,
    verifications-performed: uint
  }
)

;; Verification records per chip
(define-map chip-verifications
  { chip-id: (string-ascii 64), index: uint }
  {
    verifier: principal,
    result: bool,
    verification-level: uint,
    notes: (string-ascii 256),
    verified-at: uint
  }
)

;; Per-chip verification counter
(define-map chip-verification-count
  { chip-id: (string-ascii 64) }
  { count: uint }
)

;; Global counters
(define-data-var total-chips-registered uint u0)
(define-data-var total-chips-flagged uint u0)
(define-data-var total-transfers uint u0)
(define-data-var total-manufacturers uint u0)
(define-data-var total-verifiers uint u0)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-active-manufacturer (who principal))
  (match (map-get? manufacturers { manufacturer-id: who })
    mfr (get is-active mfr)
    false
  )
)

(define-private (is-active-verifier (who principal))
  (match (map-get? verifiers { verifier: who })
    v (get is-active v)
    false
  )
)

(define-private (chip-exists (chip-id (string-ascii 64)))
  (is-some (map-get? chips { chip-id: chip-id }))
)

;; ============================================================
;; MANUFACTURER MANAGEMENT
;; ============================================================

;; Register a new manufacturer - only contract owner can do this
(define-public (register-manufacturer
    (manufacturer-id principal)
    (name (string-ascii 64))
    (country (string-ascii 32))
    (certification-code (string-ascii 32))
  )
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? manufacturers { manufacturer-id: manufacturer-id }))
              ERR-MANUFACTURER-EXISTS)
    (asserts! (> (len name) u0) ERR-INVALID-INPUT)
    (asserts! (> (len country) u0) ERR-INVALID-INPUT)
    (map-set manufacturers
      { manufacturer-id: manufacturer-id }
      {
        name: name,
        country: country,
        certification-code: certification-code,
        registered-at: stacks-block-height,
        is-active: true,
        total-chips-registered: u0
      }
    )
    (var-set total-manufacturers (+ (var-get total-manufacturers) u1))
    (ok manufacturer-id)
  )
)

;; Deactivate a manufacturer (does not delete historical data)
(define-public (deactivate-manufacturer (manufacturer-id principal))
  (let ((mfr (unwrap! (map-get? manufacturers { manufacturer-id: manufacturer-id })
                       ERR-MANUFACTURER-NOT-FOUND)))
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set manufacturers
      { manufacturer-id: manufacturer-id }
      (merge mfr { is-active: false })
    )
    (ok true)
  )
)

;; ============================================================
;; VERIFIER MANAGEMENT
;; ============================================================

;; Add an authorized verifier - only contract owner
(define-public (add-verifier
    (verifier principal)
    (name (string-ascii 64))
  )
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? verifiers { verifier: verifier })) ERR-ALREADY-VERIFIED)
    (asserts! (> (len name) u0) ERR-INVALID-INPUT)
    (map-set verifiers
      { verifier: verifier }
      {
        name: name,
        authorized-by: tx-sender,
        authorized-at: stacks-block-height,
        is-active: true,
        verifications-performed: u0
      }
    )
    (var-set total-verifiers (+ (var-get total-verifiers) u1))
    (ok true)
  )
)

;; Remove a verifier
(define-public (remove-verifier (verifier principal))
  (let ((v (unwrap! (map-get? verifiers { verifier: verifier }) ERR-NOT-AUTHORIZED)))
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set verifiers
      { verifier: verifier }
      (merge v { is-active: false })
    )
    (ok true)
  )
)

;; ============================================================
;; CHIP REGISTRATION
;; ============================================================

;; Register a batch before registering individual chips
(define-public (register-batch
    (batch-id (string-ascii 32))
    (part-number (string-ascii 32))
    (lot-number (string-ascii 32))
    (manufacture-date uint)
  )
  (begin
    (asserts! (is-active-manufacturer tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? batches { batch-id: batch-id })) ERR-ALREADY-REGISTERED)
    (asserts! (> (len batch-id) u0) ERR-INVALID-INPUT)
    (asserts! (> (len part-number) u0) ERR-INVALID-INPUT)
    (map-set batches
      { batch-id: batch-id }
      {
        manufacturer: tx-sender,
        part-number: part-number,
        lot-number: lot-number,
        manufacture-date: manufacture-date,
        registered-at: stacks-block-height,
        chip-count: u0,
        flagged-count: u0,
        is-recalled: false
      }
    )
    (ok batch-id)
  )
)

;; Register an individual chip - only active manufacturers
(define-public (register-chip
    (chip-id (string-ascii 64))
    (batch-id (string-ascii 32))
    (part-number (string-ascii 32))
    (lot-number (string-ascii 32))
    (manufacture-date uint)
  )
  (let (
    (batch (unwrap! (map-get? batches { batch-id: batch-id }) ERR-BATCH-NOT-FOUND))
  )
    (asserts! (is-active-manufacturer tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get manufacturer batch) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (chip-exists chip-id)) ERR-ALREADY-REGISTERED)
    (asserts! (> (len chip-id) u0) ERR-INVALID-INPUT)
    (asserts! (not (get is-recalled batch)) ERR-CHIP-FLAGGED)
    ;; Store chip record
    (map-set chips
      { chip-id: chip-id }
      {
        batch-id: batch-id,
        manufacturer: tx-sender,
        part-number: part-number,
        lot-number: lot-number,
        manufacture-date: manufacture-date,
        registered-at: stacks-block-height,
        current-owner: tx-sender,
        status: STATUS-ACTIVE,
        verification-level: VERIFY-NONE,
        flagged-by: none,
        flag-reason: none,
        flagged-at: none,
        transfer-count: u0
      }
    )
    ;; Update batch chip count
    (map-set batches
      { batch-id: batch-id }
      (merge batch { chip-count: (+ (get chip-count batch) u1) })
    )
    ;; Update manufacturer chip count
    (match (map-get? manufacturers { manufacturer-id: tx-sender })
      mfr (map-set manufacturers
            { manufacturer-id: tx-sender }
            (merge mfr {
              total-chips-registered: (+ (get total-chips-registered mfr) u1)
            }))
      true
    )
    ;; Initialize verification counter for this chip
    (map-set chip-verification-count { chip-id: chip-id } { count: u0 })
    ;; Increment global counter
    (var-set total-chips-registered (+ (var-get total-chips-registered) u1))
    (ok chip-id)
  )
)

;; ============================================================
;; CHIP TRANSFER
;; ============================================================

;; Transfer ownership of a chip to a new principal
(define-public (transfer-chip
    (chip-id (string-ascii 64))
    (new-owner principal)
    (note (string-ascii 128))
  )
  (let (
    (chip (unwrap! (map-get? chips { chip-id: chip-id }) ERR-CHIP-NOT-FOUND))
    (transfer-idx (get transfer-count chip))
  )
    ;; Only current owner can transfer
    (asserts! (is-eq tx-sender (get current-owner chip)) ERR-NOT-CURRENT-OWNER)
    ;; Cannot transfer flagged or recalled chips
    (asserts! (is-eq (get status chip) STATUS-ACTIVE) ERR-CHIP-FLAGGED)
    ;; Record transfer in history
    (map-set transfer-history
      { chip-id: chip-id, index: transfer-idx }
      {
        from: tx-sender,
        to: new-owner,
        transferred-at: stacks-block-height,
        note: note
      }
    )
    ;; Update chip record with new owner and incremented transfer count
    (map-set chips
      { chip-id: chip-id }
      (merge chip {
        current-owner: new-owner,
        transfer-count: (+ transfer-idx u1)
      })
    )
    (var-set total-transfers (+ (var-get total-transfers) u1))
    (ok true)
  )
)

;; Mark chip as consumed (end of life - installed in a product)
(define-public (consume-chip
    (chip-id (string-ascii 64))
    (note (string-ascii 128))
  )
  (let (
    (chip (unwrap! (map-get? chips { chip-id: chip-id }) ERR-CHIP-NOT-FOUND))
    (transfer-idx (get transfer-count chip))
  )
    (asserts! (is-eq tx-sender (get current-owner chip)) ERR-NOT-CURRENT-OWNER)
    (asserts! (is-eq (get status chip) STATUS-ACTIVE) ERR-CHIP-FLAGGED)
    ;; Record consumption event in transfer history
    (map-set transfer-history
      { chip-id: chip-id, index: transfer-idx }
      {
        from: tx-sender,
        to: tx-sender,
        transferred-at: stacks-block-height,
        note: note
      }
    )
    (map-set chips
      { chip-id: chip-id }
      (merge chip {
        status: STATUS-CONSUMED,
        transfer-count: (+ transfer-idx u1)
      })
    )
    (ok true)
  )
)

;; ============================================================
;; COUNTERFEIT FLAGGING
;; ============================================================

;; Flag a chip as potentially counterfeit - authorized verifiers or contract owner
(define-public (flag-chip
    (chip-id (string-ascii 64))
    (reason (string-ascii 128))
  )
  (let (
    (chip (unwrap! (map-get? chips { chip-id: chip-id }) ERR-CHIP-NOT-FOUND))
    (batch (unwrap! (map-get? batches { batch-id: (get batch-id chip) }) ERR-BATCH-NOT-FOUND))
  )
    (asserts! (or (is-active-verifier tx-sender) (is-contract-owner)) ERR-NOT-AUTHORIZED)
    ;; Cannot flag recalled or consumed chips
    (asserts! (not (is-eq (get status chip) STATUS-RECALLED)) ERR-INVALID-STATUS)
    (asserts! (not (is-eq (get status chip) STATUS-CONSUMED)) ERR-INVALID-STATUS)
    (asserts! (> (len reason) u0) ERR-INVALID-INPUT)
    ;; Update chip to flagged status
    (map-set chips
      { chip-id: chip-id }
      (merge chip {
        status: STATUS-FLAGGED,
        flagged-by: (some tx-sender),
        flag-reason: (some reason),
        flagged-at: (some stacks-block-height)
      })
    )
    ;; Increment batch flagged count only on first flag transition
    (if (is-eq (get status chip) STATUS-ACTIVE)
      (map-set batches
        { batch-id: (get batch-id chip) }
        (merge batch { flagged-count: (+ (get flagged-count batch) u1) })
      )
      true
    )
    (var-set total-chips-flagged (+ (var-get total-chips-flagged) u1))
    (ok true)
  )
)

;; Recall an entire batch - sets batch recall flag so no new chips can be registered
(define-public (recall-batch (batch-id (string-ascii 32)))
  (let (
    (batch (unwrap! (map-get? batches { batch-id: batch-id }) ERR-BATCH-NOT-FOUND))
  )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set batches
      { batch-id: batch-id }
      (merge batch { is-recalled: true })
    )
    (ok true)
  )
)

;; Recall a specific chip and mark it with a reason
(define-public (recall-chip
    (chip-id (string-ascii 64))
    (reason (string-ascii 128))
  )
  (let (
    (chip (unwrap! (map-get? chips { chip-id: chip-id }) ERR-CHIP-NOT-FOUND))
  )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq (get status chip) STATUS-CONSUMED)) ERR-INVALID-STATUS)
    (map-set chips
      { chip-id: chip-id }
      (merge chip {
        status: STATUS-RECALLED,
        flagged-by: (some tx-sender),
        flag-reason: (some reason),
        flagged-at: (some stacks-block-height)
      })
    )
    (ok true)
  )
)

;; Clear a counterfeit flag after investigation proves authenticity
(define-public (clear-flag (chip-id (string-ascii 64)))
  (let (
    (chip (unwrap! (map-get? chips { chip-id: chip-id }) ERR-CHIP-NOT-FOUND))
    (batch (unwrap! (map-get? batches { batch-id: (get batch-id chip) }) ERR-BATCH-NOT-FOUND))
  )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status chip) STATUS-FLAGGED) ERR-INVALID-STATUS)
    ;; Restore chip to active status
    (map-set chips
      { chip-id: chip-id }
      (merge chip {
        status: STATUS-ACTIVE,
        flagged-by: none,
        flag-reason: none,
        flagged-at: none
      })
    )
    ;; Decrement batch flagged count (guard against underflow)
    (if (> (get flagged-count batch) u0)
      (map-set batches
        { batch-id: (get batch-id chip) }
        (merge batch { flagged-count: (- (get flagged-count batch) u1) })
      )
      true
    )
    (ok true)
  )
)

;; ============================================================
;; VERIFICATION
;; ============================================================

;; Submit a verification result for a chip
(define-public (verify-chip
    (chip-id (string-ascii 64))
    (result bool)
    (level uint)
    (notes (string-ascii 256))
  )
  (let (
    (chip (unwrap! (map-get? chips { chip-id: chip-id }) ERR-CHIP-NOT-FOUND))
    (vc-entry (unwrap! (map-get? chip-verification-count { chip-id: chip-id })
                        ERR-CHIP-NOT-FOUND))
    (v-count (get count vc-entry))
    (verifier-record (unwrap! (map-get? verifiers { verifier: tx-sender }) ERR-NOT-AUTHORIZED))
  )
    (asserts! (is-active-verifier tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (or (is-eq level VERIFY-BASIC) (is-eq level VERIFY-FULL)) ERR-INVALID-INPUT)
    ;; Record verification result
    (map-set chip-verifications
      { chip-id: chip-id, index: v-count }
      {
        verifier: tx-sender,
        result: result,
        verification-level: level,
        notes: notes,
        verified-at: stacks-block-height
      }
    )
    ;; Increment per-chip verification counter
    (map-set chip-verification-count
      { chip-id: chip-id }
      { count: (+ v-count u1) }
    )
    ;; Update verifier stats
    (map-set verifiers
      { verifier: tx-sender }
      (merge verifier-record {
        verifications-performed: (+ (get verifications-performed verifier-record) u1)
      })
    )
    ;; On passing full verification, upgrade chip verification level
    (if (and result (is-eq level VERIFY-FULL))
      (map-set chips
        { chip-id: chip-id }
        (merge chip { verification-level: VERIFY-FULL })
      )
      (if (and result
               (is-eq level VERIFY-BASIC)
               (is-eq (get verification-level chip) VERIFY-NONE))
        (map-set chips
          { chip-id: chip-id }
          (merge chip { verification-level: VERIFY-BASIC })
        )
        true
      )
    )
    ;; On failing verification, auto-flag the chip as suspect
    (if (not result)
      (begin
        (map-set chips
          { chip-id: chip-id }
          (merge chip {
            status: STATUS-FLAGGED,
            flagged-by: (some tx-sender),
            flag-reason: (some "Failed verification check"),
            flagged-at: (some stacks-block-height)
          })
        )
        (var-set total-chips-flagged (+ (var-get total-chips-flagged) u1))
      )
      true
    )
    (ok true)
  )
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

;; Get the full chip record
(define-read-only (get-chip (chip-id (string-ascii 64)))
  (map-get? chips { chip-id: chip-id })
)

;; Get chip status code
(define-read-only (get-chip-status (chip-id (string-ascii 64)))
  (match (map-get? chips { chip-id: chip-id })
    chip (ok (get status chip))
    ERR-CHIP-NOT-FOUND
  )
)

;; Returns true if chip is active and has passed at least basic verification
(define-read-only (is-chip-authentic (chip-id (string-ascii 64)))
  (match (map-get? chips { chip-id: chip-id })
    chip (ok (and
               (is-eq (get status chip) STATUS-ACTIVE)
               (> (get verification-level chip) VERIFY-NONE)
             ))
    ERR-CHIP-NOT-FOUND
  )
)

;; Returns true if chip is flagged or recalled (counterfeit risk)
(define-read-only (is-chip-suspect (chip-id (string-ascii 64)))
  (match (map-get? chips { chip-id: chip-id })
    chip (ok (or
               (is-eq (get status chip) STATUS-FLAGGED)
               (is-eq (get status chip) STATUS-RECALLED)
             ))
    ERR-CHIP-NOT-FOUND
  )
)

;; Get manufacturer record
(define-read-only (get-manufacturer (manufacturer-id principal))
  (map-get? manufacturers { manufacturer-id: manufacturer-id })
)

;; Get batch record
(define-read-only (get-batch (batch-id (string-ascii 32)))
  (map-get? batches { batch-id: batch-id })
)

;; Get a single transfer record by chip and index
(define-read-only (get-transfer
    (chip-id (string-ascii 64))
    (index uint)
  )
  (map-get? transfer-history { chip-id: chip-id, index: index })
)

;; Get a single verification record by chip and index
(define-read-only (get-verification
    (chip-id (string-ascii 64))
    (index uint)
  )
  (map-get? chip-verifications { chip-id: chip-id, index: index })
)

;; Get total number of verifications recorded for a chip
(define-read-only (get-chip-verification-count (chip-id (string-ascii 64)))
  (match (map-get? chip-verification-count { chip-id: chip-id })
    vc (ok (get count vc))
    ERR-CHIP-NOT-FOUND
  )
)

;; Get verifier record
(define-read-only (get-verifier (verifier principal))
  (map-get? verifiers { verifier: verifier })
)

;; Get global platform statistics
(define-read-only (get-platform-stats)
  {
    total-chips: (var-get total-chips-registered),
    total-flagged: (var-get total-chips-flagged),
    total-transfers: (var-get total-transfers),
    total-manufacturers: (var-get total-manufacturers),
    total-verifiers: (var-get total-verifiers),
    current-block: stacks-block-height
  }
)

;; Pre-production safety check - returns a summary tuple for line-side lookup
(define-read-only (pre-production-check (chip-id (string-ascii 64)))
  (match (map-get? chips { chip-id: chip-id })
    chip
      (ok {
        chip-id: chip-id,
        status: (get status chip),
        is-flagged: (or (is-eq (get status chip) STATUS-FLAGGED)
                        (is-eq (get status chip) STATUS-RECALLED)),
        verification-level: (get verification-level chip),
        manufacturer: (get manufacturer chip),
        part-number: (get part-number chip),
        lot-number: (get lot-number chip),
        transfer-count: (get transfer-count chip),
        flag-reason: (get flag-reason chip)
      })
    ERR-CHIP-NOT-FOUND
  )
)
