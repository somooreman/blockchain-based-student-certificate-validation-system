;; Verification Access Contract
;; Manages access control for employers and third parties to verify certificate authenticity

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-authorized (err u201))
(define-constant err-request-not-found (err u202))
(define-constant err-request-already-exists (err u203))
(define-constant err-request-already-processed (err u204))
(define-constant err-invalid-status (err u205))
(define-constant err-verifier-not-registered (err u206))
(define-constant err-verifier-already-registered (err u207))
(define-constant err-access-denied (err u208))
(define-constant err-access-expired (err u209))

;; Status codes
(define-constant status-pending u0)
(define-constant status-approved u1)
(define-constant status-rejected u2)
(define-constant status-revoked u3)

;; Data Variables
(define-data-var access-request-counter uint u0)
(define-data-var verification-counter uint u0)

;; Data Maps

;; Registered verifiers (employers, institutions, etc.)
(define-map registered-verifiers
  { verifier: principal }
  {
    organization-name: (string-ascii 100),
    verifier-type: (string-ascii 50),
    registration-date: uint,
    active: bool
  }
)

;; Access requests
(define-map access-requests
  { request-id: uint }
  {
    verifier: principal,
    certificate-id: uint,
    purpose: (string-ascii 200),
    request-date: uint,
    status: uint,
    processed-by: (optional principal),
    processed-date: (optional uint),
    expiry-date: uint
  }
)

;; Granted access permissions
(define-map access-permissions
  { verifier: principal, certificate-id: uint }
  {
    granted-date: uint,
    expiry-date: uint,
    granted-by: principal,
    access-level: uint,
    revoked: bool
  }
)

;; Verification audit trail
(define-map verification-logs
  { verification-id: uint }
  {
    verifier: principal,
    certificate-id: uint,
    verification-date: uint,
    result: bool,
    notes: (string-ascii 200)
  }
)

;; Verifier statistics
(define-map verifier-stats
  { verifier: principal }
  {
    total-requests: uint,
    approved-requests: uint,
    total-verifications: uint
  }
)

;; Private Functions

(define-private (is-registered-verifier (verifier principal))
  (match (map-get? registered-verifiers { verifier: verifier })
    verifier-data (get active verifier-data)
    false
  )
)

(define-private (has-valid-access (verifier principal) (certificate-id uint))
  (match (map-get? access-permissions { verifier: verifier, certificate-id: certificate-id })
    permission (and 
      (not (get revoked permission))
      (<= stacks-block-height (get expiry-date permission))
    )
    false
  )
)

(define-private (update-verifier-stats (verifier principal) (increment-requests bool) (increment-approved bool) (increment-verifications bool))
  (let (
    (current-stats (default-to 
      { total-requests: u0, approved-requests: u0, total-verifications: u0 }
      (map-get? verifier-stats { verifier: verifier })
    ))
  )
    (map-set verifier-stats
      { verifier: verifier }
      {
        total-requests: (if increment-requests (+ (get total-requests current-stats) u1) (get total-requests current-stats)),
        approved-requests: (if increment-approved (+ (get approved-requests current-stats) u1) (get approved-requests current-stats)),
        total-verifications: (if increment-verifications (+ (get total-verifications current-stats) u1) (get total-verifications current-stats))
      }
    )
  )
)

;; Public Functions

;; Register a verifier
(define-public (register-verifier (verifier principal) (organization-name (string-ascii 100)) (verifier-type (string-ascii 50)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-none (map-get? registered-verifiers { verifier: verifier })) err-verifier-already-registered)
    (ok (map-set registered-verifiers
      { verifier: verifier }
      {
        organization-name: organization-name,
        verifier-type: verifier-type,
        registration-date: stacks-block-height,
        active: true
      }
    ))
  )
)

;; Deactivate a verifier
(define-public (deactivate-verifier (verifier principal))
  (let (
    (verifier-data (unwrap! (map-get? registered-verifiers { verifier: verifier }) err-verifier-not-registered))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set registered-verifiers
      { verifier: verifier }
      (merge verifier-data { active: false })
    ))
  )
)

;; Request access to verify a certificate
(define-public (request-access (certificate-id uint) (purpose (string-ascii 200)) (duration-blocks uint))
  (let (
    (new-request-id (+ (var-get access-request-counter) u1))
  )
    (asserts! (is-registered-verifier tx-sender) err-not-authorized)
    (asserts! (> duration-blocks u0) err-invalid-status)
    
    (map-set access-requests
      { request-id: new-request-id }
      {
        verifier: tx-sender,
        certificate-id: certificate-id,
        purpose: purpose,
        request-date: stacks-block-height,
        status: status-pending,
        processed-by: none,
        processed-date: none,
        expiry-date: (+ stacks-block-height duration-blocks)
      }
    )
    
    (update-verifier-stats tx-sender true false false)
    (var-set access-request-counter new-request-id)
    (ok new-request-id)
  )
)

;; Approve access request
(define-public (approve-access-request (request-id uint) (access-level uint))
  (let (
    (request (unwrap! (map-get? access-requests { request-id: request-id }) err-request-not-found))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status request) status-pending) err-request-already-processed)
    
    ;; Update request status
    (map-set access-requests
      { request-id: request-id }
      (merge request {
        status: status-approved,
        processed-by: (some tx-sender),
        processed-date: (some stacks-block-height)
      })
    )
    
    ;; Grant access permission
    (map-set access-permissions
      { verifier: (get verifier request), certificate-id: (get certificate-id request) }
      {
        granted-date: stacks-block-height,
        expiry-date: (get expiry-date request),
        granted-by: tx-sender,
        access-level: access-level,
        revoked: false
      }
    )
    
    (update-verifier-stats (get verifier request) false true false)
    (ok true)
  )
)

;; Reject access request
(define-public (reject-access-request (request-id uint))
  (let (
    (request (unwrap! (map-get? access-requests { request-id: request-id }) err-request-not-found))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status request) status-pending) err-request-already-processed)
    
    (ok (map-set access-requests
      { request-id: request-id }
      (merge request {
        status: status-rejected,
        processed-by: (some tx-sender),
        processed-date: (some stacks-block-height)
      })
    ))
  )
)

;; Revoke access permission
(define-public (revoke-access (verifier principal) (certificate-id uint))
  (let (
    (permission (unwrap! (map-get? access-permissions { verifier: verifier, certificate-id: certificate-id }) err-access-denied))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set access-permissions
      { verifier: verifier, certificate-id: certificate-id }
      (merge permission { revoked: true })
    ))
  )
)

;; Log a verification attempt
(define-public (log-verification (certificate-id uint) (result bool) (notes (string-ascii 200)))
  (let (
    (new-verification-id (+ (var-get verification-counter) u1))
  )
    (asserts! (is-registered-verifier tx-sender) err-not-authorized)
    (asserts! (has-valid-access tx-sender certificate-id) err-access-denied)
    
    (map-set verification-logs
      { verification-id: new-verification-id }
      {
        verifier: tx-sender,
        certificate-id: certificate-id,
        verification-date: stacks-block-height,
        result: result,
        notes: notes
      }
    )
    
    (update-verifier-stats tx-sender false false true)
    (var-set verification-counter new-verification-id)
    (ok new-verification-id)
  )
)

;; Read-only Functions

;; Check if verifier has access to certificate
(define-read-only (check-access (verifier principal) (certificate-id uint))
  (ok (has-valid-access verifier certificate-id))
)

;; Get access request details
(define-read-only (get-access-request (request-id uint))
  (map-get? access-requests { request-id: request-id })
)

;; Get access permission details
(define-read-only (get-access-permission (verifier principal) (certificate-id uint))
  (map-get? access-permissions { verifier: verifier, certificate-id: certificate-id })
)

;; Get verifier information
(define-read-only (get-verifier-info (verifier principal))
  (map-get? registered-verifiers { verifier: verifier })
)

;; Get verifier statistics
(define-read-only (get-verifier-stats (verifier principal))
  (map-get? verifier-stats { verifier: verifier })
)

;; Get verification log
(define-read-only (get-verification-log (verification-id uint))
  (map-get? verification-logs { verification-id: verification-id })
)

;; Get total access requests
(define-read-only (get-total-access-requests)
  (ok (var-get access-request-counter))
)

;; Get total verifications
(define-read-only (get-total-verifications)
  (ok (var-get verification-counter))
)


