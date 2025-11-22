;; License Renewal Coordinator Smart Contract
;; Manages business license renewals, notifications, applications, compliance verification, and registry

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-expired (err u104))
(define-constant err-invalid-status (err u105))
(define-constant err-invalid-data (err u106))
(define-constant err-not-compliant (err u107))

;; License status constants
(define-constant status-pending u0)
(define-constant status-active u1)
(define-constant status-expired u2)
(define-constant status-revoked u3)
(define-constant status-renewal-pending u4)

;; Notification type constants
(define-constant notification-renewal-30 u0)
(define-constant notification-renewal-60 u1)
(define-constant notification-renewal-90 u2)
(define-constant notification-expiration u3)
(define-constant notification-approval u4)

;; Data Variables
(define-data-var license-nonce uint u0)
(define-data-var business-nonce uint u0)
(define-data-var notification-nonce uint u0)
(define-data-var application-nonce uint u0)

;; Data Maps

;; Business Registry
(define-map businesses
  { business-id: uint }
  {
    owner: principal,
    business-name: (string-ascii 100),
    business-type: (string-ascii 50),
    registration-date: uint,
    contact-email: (string-ascii 100),
    contact-phone: (string-ascii 20),
    is-active: bool,
    compliance-score: uint
  }
)

;; License Records
(define-map licenses
  { license-id: uint }
  {
    business-id: uint,
    license-type: (string-ascii 50),
    issue-date: uint,
    expiration-date: uint,
    status: uint,
    renewal-count: uint,
    last-compliance-check: uint,
    is-compliant: bool
  }
)

;; License Applications
(define-map applications
  { application-id: uint }
  {
    business-id: uint,
    license-type: (string-ascii 50),
    application-date: uint,
    status: uint,
    reviewed-by: (optional principal),
    review-date: (optional uint),
    notes: (string-ascii 200)
  }
)

;; Renewal Notifications
(define-map notifications
  { notification-id: uint }
  {
    business-id: uint,
    license-id: uint,
    notification-type: uint,
    scheduled-date: uint,
    sent-date: (optional uint),
    is-delivered: bool,
    is-acknowledged: bool
  }
)

;; Business to License mapping
(define-map business-licenses
  { business-id: uint, index: uint }
  { license-id: uint }
)

(define-map business-license-count
  { business-id: uint }
  { count: uint }
)

;; Compliance Records
(define-map compliance-records
  { license-id: uint, check-date: uint }
  {
    is-compliant: bool,
    compliance-details: (string-ascii 200),
    checked-by: principal
  }
)

;; Read-only functions

(define-read-only (get-business (business-id uint))
  (map-get? businesses { business-id: business-id })
)

(define-read-only (get-license (license-id uint))
  (map-get? licenses { license-id: license-id })
)

(define-read-only (get-application (application-id uint))
  (map-get? applications { application-id: application-id })
)

(define-read-only (get-notification (notification-id uint))
  (map-get? notifications { notification-id: notification-id })
)

(define-read-only (get-business-license-by-index (business-id uint) (index uint))
  (map-get? business-licenses { business-id: business-id, index: index })
)

(define-read-only (get-business-license-count (business-id uint))
  (default-to { count: u0 } (map-get? business-license-count { business-id: business-id }))
)

(define-read-only (get-compliance-record (license-id uint) (check-date uint))
  (map-get? compliance-records { license-id: license-id, check-date: check-date })
)

(define-read-only (is-license-active (license-id uint) (current-date uint))
  (match (get-license license-id)
    license-data
      (and 
        (is-eq (get status license-data) status-active)
        (> (get expiration-date license-data) current-date)
        (get is-compliant license-data)
      )
    false
  )
)

(define-read-only (needs-renewal-notification (license-id uint) (current-date uint) (days-before uint))
  (match (get-license license-id)
    license-data
      (let
        (
          (days-until-expiry (- (get expiration-date license-data) current-date))
        )
        (and
          (is-eq (get status license-data) status-active)
          (<= days-until-expiry days-before)
          (> days-until-expiry u0)
        )
      )
    false
  )
)

;; Public functions

;; Register a new business
(define-public (register-business 
  (business-name (string-ascii 100))
  (business-type (string-ascii 50))
  (contact-email (string-ascii 100))
  (contact-phone (string-ascii 20))
  (registration-date uint))
  (let
    (
      (business-id (+ (var-get business-nonce) u1))
    )
    (asserts! (> (len business-name) u0) err-invalid-data)
    (asserts! (> (len business-type) u0) err-invalid-data)
    (map-set businesses
      { business-id: business-id }
      {
        owner: tx-sender,
        business-name: business-name,
        business-type: business-type,
        registration-date: registration-date,
        contact-email: contact-email,
        contact-phone: contact-phone,
        is-active: true,
        compliance-score: u100
      }
    )
    (var-set business-nonce business-id)
    (ok business-id)
  )
)

;; Submit license application
(define-public (submit-application
  (business-id uint)
  (license-type (string-ascii 50))
  (application-date uint))
  (let
    (
      (application-id (+ (var-get application-nonce) u1))
      (business (unwrap! (get-business business-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner business)) err-unauthorized)
    (asserts! (get is-active business) err-invalid-status)
    (map-set applications
      { application-id: application-id }
      {
        business-id: business-id,
        license-type: license-type,
        application-date: application-date,
        status: status-pending,
        reviewed-by: none,
        review-date: none,
        notes: ""
      }
    )
    (var-set application-nonce application-id)
    (ok application-id)
  )
)

;; Process and approve application (admin only)
(define-public (approve-application
  (application-id uint)
  (review-date uint)
  (issue-date uint)
  (expiration-date uint)
  (notes (string-ascii 200)))
  (let
    (
      (application (unwrap! (get-application application-id) err-not-found))
      (license-id (+ (var-get license-nonce) u1))
      (business-id (get business-id application))
      (license-count (get count (get-business-license-count business-id)))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status application) status-pending) err-invalid-status)
    (asserts! (< issue-date expiration-date) err-invalid-data)
    
    ;; Update application status
    (map-set applications
      { application-id: application-id }
      (merge application {
        status: status-active,
        reviewed-by: (some tx-sender),
        review-date: (some review-date),
        notes: notes
      })
    )
    
    ;; Issue license
    (map-set licenses
      { license-id: license-id }
      {
        business-id: business-id,
        license-type: (get license-type application),
        issue-date: issue-date,
        expiration-date: expiration-date,
        status: status-active,
        renewal-count: u0,
        last-compliance-check: issue-date,
        is-compliant: true
      }
    )
    
    ;; Link license to business
    (map-set business-licenses
      { business-id: business-id, index: license-count }
      { license-id: license-id }
    )
    
    (map-set business-license-count
      { business-id: business-id }
      { count: (+ license-count u1) }
    )
    
    (var-set license-nonce license-id)
    (ok license-id)
  )
)

;; Schedule renewal notification
(define-public (schedule-renewal-notification
  (license-id uint)
  (notification-type uint)
  (scheduled-date uint))
  (let
    (
      (notification-id (+ (var-get notification-nonce) u1))
      (license (unwrap! (get-license license-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status license) status-active) err-invalid-status)
    
    (map-set notifications
      { notification-id: notification-id }
      {
        business-id: (get business-id license),
        license-id: license-id,
        notification-type: notification-type,
        scheduled-date: scheduled-date,
        sent-date: none,
        is-delivered: false,
        is-acknowledged: false
      }
    )
    
    (var-set notification-nonce notification-id)
    (ok notification-id)
  )
)

;; Mark notification as sent
(define-public (mark-notification-sent
  (notification-id uint)
  (sent-date uint))
  (let
    (
      (notification (unwrap! (get-notification notification-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set notifications
      { notification-id: notification-id }
      (merge notification {
        sent-date: (some sent-date),
        is-delivered: true
      })
    )
    (ok true)
  )
)

;; Acknowledge notification (business owner)
(define-public (acknowledge-notification (notification-id uint))
  (let
    (
      (notification (unwrap! (get-notification notification-id) err-not-found))
      (business (unwrap! (get-business (get business-id notification)) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner business)) err-unauthorized)
    (asserts! (get is-delivered notification) err-invalid-status)
    
    (map-set notifications
      { notification-id: notification-id }
      (merge notification { is-acknowledged: true })
    )
    (ok true)
  )
)

;; Process license renewal
(define-public (renew-license
  (license-id uint)
  (new-expiration-date uint)
  (renewal-date uint))
  (let
    (
      (license (unwrap! (get-license license-id) err-not-found))
      (business (unwrap! (get-business (get business-id license)) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner business)) err-unauthorized)
    (asserts! (get is-compliant license) err-not-compliant)
    (asserts! (> new-expiration-date (get expiration-date license)) err-invalid-data)
    
    (map-set licenses
      { license-id: license-id }
      (merge license {
        expiration-date: new-expiration-date,
        status: status-active,
        renewal-count: (+ (get renewal-count license) u1)
      })
    )
    (ok true)
  )
)

;; Verify compliance
(define-public (verify-compliance
  (license-id uint)
  (check-date uint)
  (is-compliant bool)
  (compliance-details (string-ascii 200)))
  (let
    (
      (license (unwrap! (get-license license-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    ;; Record compliance check
    (map-set compliance-records
      { license-id: license-id, check-date: check-date }
      {
        is-compliant: is-compliant,
        compliance-details: compliance-details,
        checked-by: tx-sender
      }
    )
    
    ;; Update license compliance status
    (map-set licenses
      { license-id: license-id }
      (merge license {
        is-compliant: is-compliant,
        last-compliance-check: check-date
      })
    )
    (ok true)
  )
)

;; Revoke license (admin only)
(define-public (revoke-license (license-id uint) (revocation-date uint))
  (let
    (
      (license (unwrap! (get-license license-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set licenses
      { license-id: license-id }
      (merge license { status: status-revoked })
    )
    (ok true)
  )
)

;; Update business information
(define-public (update-business-info
  (business-id uint)
  (contact-email (string-ascii 100))
  (contact-phone (string-ascii 20)))
  (let
    (
      (business (unwrap! (get-business business-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner business)) err-unauthorized)
    
    (map-set businesses
      { business-id: business-id }
      (merge business {
        contact-email: contact-email,
        contact-phone: contact-phone
      })
    )
    (ok true)
  )
)

;; Deactivate business
(define-public (deactivate-business (business-id uint))
  (let
    (
      (business (unwrap! (get-business business-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner business)) err-unauthorized)
    
    (map-set businesses
      { business-id: business-id }
      (merge business { is-active: false })
    )
    (ok true)
  )
)


;; title: license-renewal-coordinator
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

