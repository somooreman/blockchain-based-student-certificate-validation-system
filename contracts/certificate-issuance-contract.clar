;; Certificate Issuance Contract
;; Issues digitally signed certificates stored immutably on the blockchain

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-certificate-exists (err u102))
(define-constant err-certificate-not-found (err u103))
(define-constant err-already-revoked (err u104))
(define-constant err-invalid-data (err u105))
(define-constant err-institution-not-registered (err u106))
(define-constant err-institution-already-registered (err u107))

;; Data Variables
(define-data-var certificate-counter uint u0)

;; Data Maps
(define-map certificates
  { certificate-id: uint }
  {
    student-name: (string-ascii 100),
    student-id: (string-ascii 50),
    degree-type: (string-ascii 100),
    major: (string-ascii 100),
    institution: principal,
    issue-date: uint,
    graduation-date: uint,
    gpa: uint,
    honors: (string-ascii 50),
    issuer: principal,
    revoked: bool,
    revocation-reason: (optional (string-ascii 200))
  }
)

(define-map student-certificates
  { student-id: (string-ascii 50) }
  { certificate-ids: (list 50 uint) }
)

(define-map authorized-institutions
  { institution: principal }
  {
    name: (string-ascii 100),
    country: (string-ascii 50),
    registration-date: uint,
    active: bool
  }
)

(define-map institution-certificates
  { institution: principal }
  { issued-count: uint }
)

;; Private Functions
(define-private (is-authorized-institution (institution principal))
  (match (map-get? authorized-institutions { institution: institution })
    inst-data (get active inst-data)
    false
  )
)

;; Public Functions

;; Register an institution (only contract owner)
(define-public (register-institution (institution principal) (name (string-ascii 100)) (country (string-ascii 50)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-none (map-get? authorized-institutions { institution: institution })) err-institution-already-registered)
    (ok (map-set authorized-institutions
      { institution: institution }
      {
        name: name,
        country: country,
        registration-date: stacks-block-height,
        active: true
      }
    ))
  )
)

;; Deactivate an institution
(define-public (deactivate-institution (institution principal))
  (let (
    (inst-data (unwrap! (map-get? authorized-institutions { institution: institution }) err-institution-not-registered))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-institutions
      { institution: institution }
      (merge inst-data { active: false })
    ))
  )
)

;; Issue a certificate
(define-public (issue-certificate
  (student-name (string-ascii 100))
  (student-id (string-ascii 50))
  (degree-type (string-ascii 100))
  (major (string-ascii 100))
  (graduation-date uint)
  (gpa uint)
  (honors (string-ascii 50))
)
  (let (
    (new-certificate-id (+ (var-get certificate-counter) u1))
    (existing-certs (default-to { certificate-ids: (list) } (map-get? student-certificates { student-id: student-id })))
  )
    (asserts! (is-authorized-institution tx-sender) err-not-authorized)
    (asserts! (> (len student-name) u0) err-invalid-data)
    (asserts! (> (len student-id) u0) err-invalid-data)
    (asserts! (> (len degree-type) u0) err-invalid-data)
    
    ;; Store certificate
    (map-set certificates
      { certificate-id: new-certificate-id }
      {
        student-name: student-name,
        student-id: student-id,
        degree-type: degree-type,
        major: major,
        institution: tx-sender,
        issue-date: stacks-block-height,
        graduation-date: graduation-date,
        gpa: gpa,
        honors: honors,
        issuer: tx-sender,
        revoked: false,
        revocation-reason: none
      }
    )
    
    ;; Update student certificate list
    (map-set student-certificates
      { student-id: student-id }
      { certificate-ids: (unwrap-panic (as-max-len? (append (get certificate-ids existing-certs) new-certificate-id) u50)) }
    )
    
    ;; Update institution count
    (match (map-get? institution-certificates { institution: tx-sender })
      existing (map-set institution-certificates { institution: tx-sender } { issued-count: (+ (get issued-count existing) u1) })
      (map-set institution-certificates { institution: tx-sender } { issued-count: u1 })
    )
    
    ;; Increment counter
    (var-set certificate-counter new-certificate-id)
    (ok new-certificate-id)
  )
)

;; Revoke a certificate
(define-public (revoke-certificate (certificate-id uint) (reason (string-ascii 200)))
  (let (
    (cert (unwrap! (map-get? certificates { certificate-id: certificate-id }) err-certificate-not-found))
  )
    (asserts! (is-eq tx-sender (get institution cert)) err-not-authorized)
    (asserts! (not (get revoked cert)) err-already-revoked)
    
    (ok (map-set certificates
      { certificate-id: certificate-id }
      (merge cert {
        revoked: true,
        revocation-reason: (some reason)
      })
    ))
  )
)

;; Read-only Functions

;; Get certificate details
(define-read-only (get-certificate (certificate-id uint))
  (map-get? certificates { certificate-id: certificate-id })
)

;; Check if certificate is valid (exists and not revoked)
(define-read-only (is-certificate-valid (certificate-id uint))
  (match (map-get? certificates { certificate-id: certificate-id })
    cert (ok (not (get revoked cert)))
    err-certificate-not-found
  )
)

;; Get student certificates
(define-read-only (get-student-certificates (student-id (string-ascii 50)))
  (map-get? student-certificates { student-id: student-id })
)

;; Get institution info
(define-read-only (get-institution-info (institution principal))
  (map-get? authorized-institutions { institution: institution })
)

;; Get total certificates issued by institution
(define-read-only (get-institution-issued-count (institution principal))
  (match (map-get? institution-certificates { institution: institution })
    data (ok (get issued-count data))
    (ok u0)
  )
)

;; Get total certificates issued
(define-read-only (get-total-certificates)
  (ok (var-get certificate-counter))
)

;; Verify certificate authenticity
(define-read-only (verify-certificate (certificate-id uint) (expected-student-id (string-ascii 50)))
  (match (map-get? certificates { certificate-id: certificate-id })
    cert (ok {
      valid: (and (is-eq (get student-id cert) expected-student-id) (not (get revoked cert))),
      institution: (get institution cert),
      issue-date: (get issue-date cert)
    })
    err-certificate-not-found
  )
)

