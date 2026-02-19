;; Professional License Registry
;; A robust smart contract for managing professional licenses on the Stacks blockchain

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-LICENSE-NOT-FOUND (err u101))
(define-constant ERR-LICENSE-ALREADY-EXISTS (err u102))
(define-constant ERR-LICENSE-EXPIRED (err u103))
(define-constant ERR-LICENSE-SUSPENDED (err u104))
(define-constant ERR-LICENSE-REVOKED (err u105))
(define-constant ERR-INVALID-EXPIRY (err u106))
(define-constant ERR-INVALID-INPUT (err u107))
(define-constant ERR-ISSUER-NOT-FOUND (err u108))
(define-constant ERR-ISSUER-ALREADY-EXISTS (err u109))
(define-constant ERR-NOT-ISSUER (err u110))
(define-constant ERR-RENEWAL-NOT-DUE (err u111))
(define-constant ERR-INVALID-FEE (err u112))
(define-constant ERR-TRANSFER-FAILED (err u113))

(define-constant STATUS-ACTIVE u1)
(define-constant STATUS-SUSPENDED u2)
(define-constant STATUS-REVOKED u3)
(define-constant STATUS-EXPIRED u4)

(define-constant RENEWAL-WINDOW u144)
(define-constant LICENSE-FEE u1000000)
(define-constant RENEWAL-FEE u500000)

(define-constant MAX-LICENSE-ID u1000000)
(define-constant MAX-ISSUER-ID u1000000)

;; ============================================================
;; DATA MAPS AND VARS
;; ============================================================

(define-data-var license-counter uint u0)
(define-data-var issuer-counter uint u0)
(define-data-var total-fees-collected uint u0)

(define-map licenses
  { license-id: uint }
  {
    holder: principal,
    issuer-id: uint,
    profession: (string-ascii 64),
    license-number: (string-ascii 32),
    issue-block: uint,
    expiry-block: uint,
    status: uint,
    metadata-url: (string-ascii 256),
    renewal-count: uint,
    last-updated: uint
  }
)

(define-map license-by-number
  { license-number: (string-ascii 32) }
  { license-id: uint }
)

(define-map holder-licenses
  { holder: principal }
  { license-ids: (list 20 uint) }
)

(define-map issuers
  { issuer-id: uint }
  {
    issuer-address: principal,
    name: (string-ascii 64),
    profession: (string-ascii 64),
    is-active: bool,
    licenses-issued: uint,
    registered-at: uint
  }
)

(define-map issuer-by-address
  { issuer-address: principal }
  { issuer-id: uint }
)

(define-map license-history
  { license-id: uint, entry: uint }
  {
    action: (string-ascii 32),
    performed-by: principal,
    block-height: uint,
    notes: (string-ascii 128)
  }
)

(define-map license-history-count
  { license-id: uint }
  { count: uint }
)

(define-map admins
  { admin: principal }
  { is-active: bool }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-admin (caller principal))
  (or
    (is-eq caller CONTRACT-OWNER)
    (default-to false (get is-active (map-get? admins { admin: caller })))
  )
)

(define-private (is-valid-issuer (caller principal))
  (match (map-get? issuer-by-address { issuer-address: caller })
    issuer-data
      (match (map-get? issuers { issuer-id: (get issuer-id issuer-data) })
        issuer (get is-active issuer)
        false)
    false)
)

(define-private (get-issuer-id-for (caller principal))
  (match (map-get? issuer-by-address { issuer-address: caller })
    data (get issuer-id data)
    u0)
)

(define-private (log-history (license-id uint) (action (string-ascii 32)) (performer principal) (notes (string-ascii 128)))
  (let (
    (current-count (default-to u0 (get count (map-get? license-history-count { license-id: license-id }))))
    (new-count (+ current-count u1))
  )
    (map-set license-history
      { license-id: license-id, entry: current-count }
      {
        action: action,
        performed-by: performer,
        block-height: stacks-block-height,
        notes: notes
      }
    )
    (map-set license-history-count { license-id: license-id } { count: new-count })
  )
)

(define-private (add-license-to-holder (holder principal) (license-id uint))
  (let (
    (current (default-to { license-ids: (list) } (map-get? holder-licenses { holder: holder })))
    (current-ids (get license-ids current))
  )
    (map-set holder-licenses
      { holder: holder }
      { license-ids: (unwrap-panic (as-max-len? (append current-ids license-id) u20)) }
    )
  )
)

(define-private (is-license-valid (license-id uint))
  (match (map-get? licenses { license-id: license-id })
    license
      (and
        (is-eq (get status license) STATUS-ACTIVE)
        (> (get expiry-block license) stacks-block-height)
      )
    false)
)

(define-private (validate-license-id (license-id uint))
  (and (> license-id u0) (<= license-id MAX-LICENSE-ID))
)

(define-private (validate-issuer-id (issuer-id uint))
  (and (> issuer-id u0) (<= issuer-id MAX-ISSUER-ID))
)

(define-private (validate-principal (addr principal))
  (not (is-eq addr (as-contract tx-sender)))
)

;; ============================================================
;; ADMIN FUNCTIONS
;; ============================================================

(define-public (add-admin (new-admin principal))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq new-admin CONTRACT-OWNER)) ERR-INVALID-INPUT)
    (asserts! (validate-principal new-admin) ERR-INVALID-INPUT)
    (map-set admins { admin: new-admin } { is-active: true })
    (ok true)
  )
)

(define-public (remove-admin (admin principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (validate-principal admin) ERR-INVALID-INPUT)
    (asserts! (not (is-eq admin CONTRACT-OWNER)) ERR-INVALID-INPUT)
    (map-set admins { admin: admin } { is-active: false })
    (ok true)
  )
)

;; ============================================================
;; ISSUER MANAGEMENT
;; ============================================================

(define-public (register-issuer (name (string-ascii 64)) (profession (string-ascii 64)))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? issuer-by-address { issuer-address: tx-sender })) ERR-ISSUER-ALREADY-EXISTS)
    (asserts! (> (len name) u0) ERR-INVALID-INPUT)
    (asserts! (> (len profession) u0) ERR-INVALID-INPUT)
    (let (
      (new-id (+ (var-get issuer-counter) u1))
    )
      (var-set issuer-counter new-id)
      (map-set issuers
        { issuer-id: new-id }
        {
          issuer-address: tx-sender,
          name: name,
          profession: profession,
          is-active: true,
          licenses-issued: u0,
          registered-at: stacks-block-height
        }
      )
      (map-set issuer-by-address
        { issuer-address: tx-sender }
        { issuer-id: new-id }
      )
      (ok new-id)
    )
  )
)

(define-public (register-issuer-for (issuer-address principal) (name (string-ascii 64)) (profession (string-ascii 64)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (validate-principal issuer-address) ERR-INVALID-INPUT)
    (asserts! (not (is-eq issuer-address CONTRACT-OWNER)) ERR-INVALID-INPUT)
    (asserts! (is-none (map-get? issuer-by-address { issuer-address: issuer-address })) ERR-ISSUER-ALREADY-EXISTS)
    (asserts! (> (len name) u0) ERR-INVALID-INPUT)
    (asserts! (> (len profession) u0) ERR-INVALID-INPUT)
    (let (
      (new-id (+ (var-get issuer-counter) u1))
      (validated-address issuer-address)
    )
      (var-set issuer-counter new-id)
      (map-set issuers
        { issuer-id: new-id }
        {
          issuer-address: validated-address,
          name: name,
          profession: profession,
          is-active: true,
          licenses-issued: u0,
          registered-at: stacks-block-height
        }
      )
      (map-set issuer-by-address
        { issuer-address: validated-address }
        { issuer-id: new-id }
      )
      (ok new-id)
    )
  )
)

(define-public (deactivate-issuer (issuer-id uint))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (validate-issuer-id issuer-id) ERR-INVALID-INPUT)
    (let ((validated-id issuer-id))
      (match (map-get? issuers { issuer-id: validated-id })
        issuer
          (begin
            (map-set issuers
              { issuer-id: validated-id }
              (merge issuer { is-active: false })
            )
            (ok true)
          )
        ERR-ISSUER-NOT-FOUND)
    )
  )
)

(define-public (reactivate-issuer (issuer-id uint))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (validate-issuer-id issuer-id) ERR-INVALID-INPUT)
    (let ((validated-id issuer-id))
      (match (map-get? issuers { issuer-id: validated-id })
        issuer
          (begin
            (map-set issuers
              { issuer-id: validated-id }
              (merge issuer { is-active: true })
            )
            (ok true)
          )
        ERR-ISSUER-NOT-FOUND)
    )
  )
)

;; ============================================================
;; LICENSE ISSUANCE
;; ============================================================

(define-public (issue-license
  (holder principal)
  (profession (string-ascii 64))
  (license-number (string-ascii 32))
  (validity-blocks uint)
  (metadata-url (string-ascii 256))
)
  (begin
    (asserts! (is-valid-issuer tx-sender) ERR-NOT-ISSUER)
    (asserts! (validate-principal holder) ERR-INVALID-INPUT)
    (asserts! (is-none (map-get? license-by-number { license-number: license-number })) ERR-LICENSE-ALREADY-EXISTS)
    (asserts! (> validity-blocks u0) ERR-INVALID-EXPIRY)
    (asserts! (> (len license-number) u0) ERR-INVALID-INPUT)
    (asserts! (> (len profession) u0) ERR-INVALID-INPUT)
    (asserts! (> (len metadata-url) u0) ERR-INVALID-INPUT)
    (try! (stx-transfer? LICENSE-FEE tx-sender (as-contract tx-sender)))
    (var-set total-fees-collected (+ (var-get total-fees-collected) LICENSE-FEE))
    (let (
      (new-id (+ (var-get license-counter) u1))
      (issuer-id (get-issuer-id-for tx-sender))
      (expiry (+ stacks-block-height validity-blocks))
      (validated-holder holder)
      (validated-url metadata-url)
    )
      (var-set license-counter new-id)
      (map-set licenses
        { license-id: new-id }
        {
          holder: validated-holder,
          issuer-id: issuer-id,
          profession: profession,
          license-number: license-number,
          issue-block: stacks-block-height,
          expiry-block: expiry,
          status: STATUS-ACTIVE,
          metadata-url: validated-url,
          renewal-count: u0,
          last-updated: stacks-block-height
        }
      )
      (map-set license-by-number
        { license-number: license-number }
        { license-id: new-id }
      )
      (add-license-to-holder validated-holder new-id)
      (match (map-get? issuers { issuer-id: issuer-id })
        issuer
          (map-set issuers
            { issuer-id: issuer-id }
            (merge issuer { licenses-issued: (+ (get licenses-issued issuer) u1) })
          )
        false
      )
      (log-history new-id "ISSUED" tx-sender "License issued successfully")
      (ok new-id)
    )
  )
)

;; ============================================================
;; LICENSE MANAGEMENT
;; ============================================================

(define-public (renew-license (license-id uint) (extension-blocks uint))
  (begin
    (asserts! (is-valid-issuer tx-sender) ERR-NOT-ISSUER)
    (asserts! (validate-license-id license-id) ERR-INVALID-INPUT)
    (asserts! (> extension-blocks u0) ERR-INVALID-EXPIRY)
    (let ((validated-id license-id))
      (match (map-get? licenses { license-id: validated-id })
        license
          (begin
            (asserts! (not (is-eq (get status license) STATUS-REVOKED)) ERR-LICENSE-REVOKED)
            (asserts! (not (is-eq (get status license) STATUS-SUSPENDED)) ERR-LICENSE-SUSPENDED)
            (asserts! (<= stacks-block-height (+ (get expiry-block license) RENEWAL-WINDOW)) ERR-RENEWAL-NOT-DUE)
            (try! (stx-transfer? RENEWAL-FEE tx-sender (as-contract tx-sender)))
            (var-set total-fees-collected (+ (var-get total-fees-collected) RENEWAL-FEE))
            (let (
              (new-expiry (+ (get expiry-block license) extension-blocks))
            )
              (map-set licenses
                { license-id: validated-id }
                (merge license {
                  expiry-block: new-expiry,
                  status: STATUS-ACTIVE,
                  renewal-count: (+ (get renewal-count license) u1),
                  last-updated: stacks-block-height
                })
              )
              (log-history validated-id "RENEWED" tx-sender "License renewed")
              (ok new-expiry)
            )
          )
        ERR-LICENSE-NOT-FOUND)
    )
  )
)

(define-public (suspend-license (license-id uint) (reason (string-ascii 128)))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (validate-license-id license-id) ERR-INVALID-INPUT)
    (asserts! (> (len reason) u0) ERR-INVALID-INPUT)
    (let (
      (validated-id license-id)
      (validated-reason reason)
    )
      (match (map-get? licenses { license-id: validated-id })
        license
          (begin
            (asserts! (is-eq (get status license) STATUS-ACTIVE) ERR-LICENSE-NOT-FOUND)
            (map-set licenses
              { license-id: validated-id }
              (merge license { status: STATUS-SUSPENDED, last-updated: stacks-block-height })
            )
            (log-history validated-id "SUSPENDED" tx-sender validated-reason)
            (ok true)
          )
        ERR-LICENSE-NOT-FOUND)
    )
  )
)

(define-public (reinstate-license (license-id uint) (notes (string-ascii 128)))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (validate-license-id license-id) ERR-INVALID-INPUT)
    (asserts! (> (len notes) u0) ERR-INVALID-INPUT)
    (let (
      (validated-id license-id)
      (validated-notes notes)
    )
      (match (map-get? licenses { license-id: validated-id })
        license
          (begin
            (asserts! (is-eq (get status license) STATUS-SUSPENDED) ERR-LICENSE-NOT-FOUND)
            (asserts! (> (get expiry-block license) stacks-block-height) ERR-LICENSE-EXPIRED)
            (map-set licenses
              { license-id: validated-id }
              (merge license { status: STATUS-ACTIVE, last-updated: stacks-block-height })
            )
            (log-history validated-id "REINSTATED" tx-sender validated-notes)
            (ok true)
          )
        ERR-LICENSE-NOT-FOUND)
    )
  )
)

(define-public (revoke-license (license-id uint) (reason (string-ascii 128)))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (validate-license-id license-id) ERR-INVALID-INPUT)
    (asserts! (> (len reason) u0) ERR-INVALID-INPUT)
    (let (
      (validated-id license-id)
      (validated-reason reason)
    )
      (match (map-get? licenses { license-id: validated-id })
        license
          (begin
            (asserts! (not (is-eq (get status license) STATUS-REVOKED)) ERR-LICENSE-REVOKED)
            (map-set licenses
              { license-id: validated-id }
              (merge license { status: STATUS-REVOKED, last-updated: stacks-block-height })
            )
            (log-history validated-id "REVOKED" tx-sender validated-reason)
            (ok true)
          )
        ERR-LICENSE-NOT-FOUND)
    )
  )
)

(define-public (update-metadata (license-id uint) (new-url (string-ascii 256)))
  (begin
    (asserts! (validate-license-id license-id) ERR-INVALID-INPUT)
    (asserts! (> (len new-url) u0) ERR-INVALID-INPUT)
    (let (
      (validated-id license-id)
      (validated-url new-url)
    )
      (match (map-get? licenses { license-id: validated-id })
        license
          (begin
            (asserts!
              (or
                (is-eq tx-sender (get holder license))
                (is-admin tx-sender)
                (is-valid-issuer tx-sender)
              )
              ERR-NOT-AUTHORIZED
            )
            (asserts! (not (is-eq (get status license) STATUS-REVOKED)) ERR-LICENSE-REVOKED)
            (map-set licenses
              { license-id: validated-id }
              (merge license { metadata-url: validated-url, last-updated: stacks-block-height })
            )
            (log-history validated-id "METADATA-UPDATED" tx-sender "Metadata URL updated")
            (ok true)
          )
        ERR-LICENSE-NOT-FOUND)
    )
  )
)

(define-public (mark-expired (license-id uint))
  (begin
    (asserts! (validate-license-id license-id) ERR-INVALID-INPUT)
    (let ((validated-id license-id))
      (match (map-get? licenses { license-id: validated-id })
        license
          (begin
            (asserts! (> stacks-block-height (get expiry-block license)) ERR-INVALID-INPUT)
            (asserts! (is-eq (get status license) STATUS-ACTIVE) ERR-LICENSE-NOT-FOUND)
            (map-set licenses
              { license-id: validated-id }
              (merge license { status: STATUS-EXPIRED, last-updated: stacks-block-height })
            )
            (log-history validated-id "EXPIRED" tx-sender "License marked as expired")
            (ok true)
          )
        ERR-LICENSE-NOT-FOUND)
    )
  )
)

;; ============================================================
;; FEE WITHDRAWAL
;; ============================================================

(define-public (withdraw-fees (amount uint) (recipient principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-FEE)
    (asserts! (validate-principal recipient) ERR-INVALID-INPUT)
    (let ((validated-recipient recipient))
      (try! (as-contract (stx-transfer? amount tx-sender validated-recipient)))
      (ok true)
    )
  )
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

(define-read-only (get-license (license-id uint))
  (map-get? licenses { license-id: license-id })
)

(define-read-only (get-license-by-number (license-number (string-ascii 32)))
  (match (map-get? license-by-number { license-number: license-number })
    data (map-get? licenses { license-id: (get license-id data) })
    none)
)

(define-read-only (get-license-status (license-id uint))
  (match (map-get? licenses { license-id: license-id })
    license
      (if (and (is-eq (get status license) STATUS-ACTIVE) (<= (get expiry-block license) stacks-block-height))
        (ok STATUS-EXPIRED)
        (ok (get status license))
      )
    ERR-LICENSE-NOT-FOUND)
)

(define-read-only (verify-license (license-id uint))
  (ok (is-license-valid license-id))
)

(define-read-only (verify-by-number (license-number (string-ascii 32)))
  (match (map-get? license-by-number { license-number: license-number })
    data (ok (is-license-valid (get license-id data)))
    (ok false))
)

(define-read-only (get-holder-licenses (holder principal))
  (default-to { license-ids: (list) } (map-get? holder-licenses { holder: holder }))
)

(define-read-only (get-issuer (issuer-id uint))
  (map-get? issuers { issuer-id: issuer-id })
)

(define-read-only (get-issuer-by-address (issuer-address principal))
  (match (map-get? issuer-by-address { issuer-address: issuer-address })
    data (map-get? issuers { issuer-id: (get issuer-id data) })
    none)
)

(define-read-only (get-license-history-entry (license-id uint) (entry uint))
  (map-get? license-history { license-id: license-id, entry: entry })
)

(define-read-only (get-license-history-count (license-id uint))
  (default-to u0 (get count (map-get? license-history-count { license-id: license-id })))
)

(define-read-only (get-total-licenses)
  (var-get license-counter)
)

(define-read-only (get-total-issuers)
  (var-get issuer-counter)
)

(define-read-only (get-total-fees-collected)
  (var-get total-fees-collected)
)

(define-read-only (get-contract-balance)
  (stx-get-balance (as-contract tx-sender))
)

(define-read-only (is-license-near-expiry (license-id uint) (warning-blocks uint))
  (match (map-get? licenses { license-id: license-id })
    license
      (ok (and
        (is-eq (get status license) STATUS-ACTIVE)
        (<= (get expiry-block license) (+ stacks-block-height warning-blocks))
        (> (get expiry-block license) stacks-block-height)
      ))
    ERR-LICENSE-NOT-FOUND)
)

(define-read-only (get-blocks-until-expiry (license-id uint))
  (match (map-get? licenses { license-id: license-id })
    license
      (if (> (get expiry-block license) stacks-block-height)
        (ok (- (get expiry-block license) stacks-block-height))
        (ok u0)
      )
    ERR-LICENSE-NOT-FOUND)
)

(define-read-only (check-admin (address principal))
  (is-admin address)
)

(define-read-only (check-issuer (address principal))
  (is-valid-issuer address)
)

(define-read-only (get-license-fee)
  (ok LICENSE-FEE)
)

(define-read-only (get-renewal-fee)
  (ok RENEWAL-FEE)
)