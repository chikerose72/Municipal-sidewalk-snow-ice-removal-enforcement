;; title: snow-removal-enforcer
;; version: 1.0.0
;; summary: Municipal sidewalk snow and ice removal enforcement system
;; description: Enforce clearing requirements, issue citations, coordinate municipal removal, bill property owners, and ensure pedestrian safety

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-event-not-active (err u105))
(define-constant err-payment-required (err u106))
(define-constant err-invalid-amount (err u107))

;; Status constants
(define-constant event-active u1)
(define-constant event-expired u2)
(define-constant event-resolved u3)

(define-constant violation-unpaid u1)
(define-constant violation-paid u2)
(define-constant violation-appealed u3)
(define-constant violation-dismissed u4)

(define-constant removal-scheduled u1)
(define-constant removal-in-progress u2)
(define-constant removal-completed u3)

(define-constant property-compliant u1)
(define-constant property-non-compliant u2)
(define-constant property-pending u3)

;; Data Variables
(define-data-var event-id-nonce uint u0)
(define-data-var property-id-nonce uint u0)
(define-data-var violation-id-nonce uint u0)
(define-data-var removal-id-nonce uint u0)
(define-data-var incident-id-nonce uint u0)

;; Data Maps

;; Properties
(define-map properties
  { property-id: uint }
  {
    owner: principal,
    street-address: (string-ascii 200),
    sidewalk-frontage: uint,
    registered-at: uint,
    total-violations: uint,
    total-removals: uint
  }
)

;; Snow Events
(define-map snow-events
  { event-id: uint }
  {
    event-name: (string-ascii 100),
    declared-at: uint,
    clearing-deadline: uint,
    affected-area: (string-ascii 200),
    status: uint,
    declared-by: principal
  }
)

;; Violations
(define-map violations
  { violation-id: uint }
  {
    property-id: uint,
    event-id: uint,
    issued-at: uint,
    fine-amount: uint,
    status: uint,
    issued-by: principal,
    notes: (string-ascii 500)
  }
)

;; Municipal Removals
(define-map municipal-removals
  { removal-id: uint }
  {
    property-id: uint,
    event-id: uint,
    scheduled-at: uint,
    completed-at: uint,
    service-cost: uint,
    status: uint,
    crew-assigned: (string-ascii 100)
  }
)

;; Property Balances
(define-map property-balances
  { property-id: uint }
  {
    outstanding-fines: uint,
    service-charges: uint,
    total-due: uint,
    has-lien: bool
  }
)

;; Incidents
(define-map incidents
  { incident-id: uint }
  {
    property-id: uint,
    incident-type: (string-ascii 100),
    reported-at: uint,
    severity: uint,
    was-compliant: bool,
    reported-by: principal
  }
)

;; Property lookup by owner
(define-map owner-properties
  { owner: principal, property-index: uint }
  { property-id: uint }
)

(define-map owner-property-count
  { owner: principal }
  { count: uint }
)

;; Enforcement officers
(define-map enforcement-officers
  { officer: principal }
  {
    badge-number: (string-ascii 50),
    authorized-at: uint,
    is-active: bool
  }
)

;; Public Functions

;; Register a property
(define-public (register-property (owner principal) (street-address (string-ascii 200)) (sidewalk-frontage uint))
  (let
    (
      (new-property-id (+ (var-get property-id-nonce) u1))
      (owner-count (default-to { count: u0 } (map-get? owner-property-count { owner: owner })))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> sidewalk-frontage u0) err-invalid-amount)
    
    (map-set properties
      { property-id: new-property-id }
      {
        owner: owner,
        street-address: street-address,
        sidewalk-frontage: sidewalk-frontage,
        registered-at: block-height,
        total-violations: u0,
        total-removals: u0
      }
    )
    
    (map-set owner-properties
      { owner: owner, property-index: (get count owner-count) }
      { property-id: new-property-id }
    )
    
    (map-set owner-property-count
      { owner: owner }
      { count: (+ (get count owner-count) u1) }
    )
    
    (map-set property-balances
      { property-id: new-property-id }
      { outstanding-fines: u0, service-charges: u0, total-due: u0, has-lien: false }
    )
    
    (var-set property-id-nonce new-property-id)
    (ok new-property-id)
  )
)

;; Declare a snow event
(define-public (declare-snow-event (event-name (string-ascii 100)) (hours-to-clear uint) (affected-area (string-ascii 200)))
  (let
    (
      (new-event-id (+ (var-get event-id-nonce) u1))
      (deadline (+ block-height hours-to-clear))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> hours-to-clear u0) err-invalid-amount)
    
    (map-set snow-events
      { event-id: new-event-id }
      {
        event-name: event-name,
        declared-at: block-height,
        clearing-deadline: deadline,
        affected-area: affected-area,
        status: event-active,
        declared-by: tx-sender
      }
    )
    (var-set event-id-nonce new-event-id)
    (ok new-event-id)
  )
)

;; Authorize enforcement officer
(define-public (authorize-officer (officer principal) (badge-number (string-ascii 50)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set enforcement-officers
      { officer: officer }
      { badge-number: badge-number, authorized-at: block-height, is-active: true }
    )
    (ok true)
  )
)

;; Issue a violation
(define-public (issue-violation (property-id uint) (event-id uint) (fine-amount uint) (notes (string-ascii 500)))
  (let
    (
      (new-violation-id (+ (var-get violation-id-nonce) u1))
      (property (unwrap! (map-get? properties { property-id: property-id }) err-not-found))
      (event (unwrap! (map-get? snow-events { event-id: event-id }) err-not-found))
      (balance (unwrap! (map-get? property-balances { property-id: property-id }) err-not-found))
      (officer-auth (map-get? enforcement-officers { officer: tx-sender }))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-some officer-auth)) err-unauthorized)
    (asserts! (is-eq (get status event) event-active) err-event-not-active)
    (asserts! (> fine-amount u0) err-invalid-amount)
    
    (map-set violations
      { violation-id: new-violation-id }
      {
        property-id: property-id,
        event-id: event-id,
        issued-at: block-height,
        fine-amount: fine-amount,
        status: violation-unpaid,
        issued-by: tx-sender,
        notes: notes
      }
    )
    
    (map-set properties
      { property-id: property-id }
      (merge property { total-violations: (+ (get total-violations property) u1) })
    )
    
    (map-set property-balances
      { property-id: property-id }
      (merge balance {
        outstanding-fines: (+ (get outstanding-fines balance) fine-amount),
        total-due: (+ (get total-due balance) fine-amount)
      })
    )
    
    (var-set violation-id-nonce new-violation-id)
    (ok new-violation-id)
  )
)

;; Schedule municipal removal
(define-public (schedule-municipal-removal (property-id uint) (event-id uint) (service-cost uint) (crew-assigned (string-ascii 100)))
  (let
    (
      (new-removal-id (+ (var-get removal-id-nonce) u1))
      (property (unwrap! (map-get? properties { property-id: property-id }) err-not-found))
      (event (unwrap! (map-get? snow-events { event-id: event-id }) err-not-found))
      (balance (unwrap! (map-get? property-balances { property-id: property-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> service-cost u0) err-invalid-amount)
    
    (map-set municipal-removals
      { removal-id: new-removal-id }
      {
        property-id: property-id,
        event-id: event-id,
        scheduled-at: block-height,
        completed-at: u0,
        service-cost: service-cost,
        status: removal-scheduled,
        crew-assigned: crew-assigned
      }
    )
    
    (map-set properties
      { property-id: property-id }
      (merge property { total-removals: (+ (get total-removals property) u1) })
    )
    
    (map-set property-balances
      { property-id: property-id }
      (merge balance {
        service-charges: (+ (get service-charges balance) service-cost),
        total-due: (+ (get total-due balance) service-cost)
      })
    )
    
    (var-set removal-id-nonce new-removal-id)
    (ok new-removal-id)
  )
)

;; Complete municipal removal
(define-public (complete-removal (removal-id uint))
  (let
    (
      (removal (unwrap! (map-get? municipal-removals { removal-id: removal-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (is-eq (get status removal) removal-completed)) err-invalid-status)
    
    (map-set municipal-removals
      { removal-id: removal-id }
      (merge removal { completed-at: block-height, status: removal-completed })
    )
    (ok true)
  )
)

;; Process payment
(define-public (process-payment (property-id uint) (amount uint))
  (let
    (
      (property (unwrap! (map-get? properties { property-id: property-id }) err-not-found))
      (balance (unwrap! (map-get? property-balances { property-id: property-id }) err-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-eq tx-sender (get owner property))) err-unauthorized)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (<= amount (get total-due balance)) err-invalid-amount)
    
    (map-set property-balances
      { property-id: property-id }
      (merge balance { total-due: (- (get total-due balance) amount) })
    )
    (ok true)
  )
)

;; File lien
(define-public (file-lien (property-id uint))
  (let
    (
      (balance (unwrap! (map-get? property-balances { property-id: property-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> (get total-due balance) u0) err-payment-required)
    
    (map-set property-balances
      { property-id: property-id }
      (merge balance { has-lien: true })
    )
    (ok true)
  )
)

;; Report incident
(define-public (report-incident (property-id uint) (incident-type (string-ascii 100)) (severity uint) (was-compliant bool))
  (let
    (
      (new-incident-id (+ (var-get incident-id-nonce) u1))
      (property (unwrap! (map-get? properties { property-id: property-id }) err-not-found))
    )
    (asserts! (and (>= severity u1) (<= severity u5)) err-invalid-amount)
    
    (map-set incidents
      { incident-id: new-incident-id }
      {
        property-id: property-id,
        incident-type: incident-type,
        reported-at: block-height,
        severity: severity,
        was-compliant: was-compliant,
        reported-by: tx-sender
      }
    )
    (var-set incident-id-nonce new-incident-id)
    (ok new-incident-id)
  )
)

;; Dismiss violation
(define-public (dismiss-violation (violation-id uint))
  (let
    (
      (violation (unwrap! (map-get? violations { violation-id: violation-id }) err-not-found))
      (balance (unwrap! (map-get? property-balances { property-id: (get property-id violation) }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (is-eq (get status violation) violation-dismissed)) err-invalid-status)
    
    (map-set violations
      { violation-id: violation-id }
      (merge violation { status: violation-dismissed })
    )
    
    (map-set property-balances
      { property-id: (get property-id violation) }
      (merge balance {
        outstanding-fines: (- (get outstanding-fines balance) (get fine-amount violation)),
        total-due: (- (get total-due balance) (get fine-amount violation))
      })
    )
    (ok true)
  )
)

;; Resolve snow event
(define-public (resolve-event (event-id uint))
  (let
    (
      (event (unwrap! (map-get? snow-events { event-id: event-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set snow-events
      { event-id: event-id }
      (merge event { status: event-resolved })
    )
    (ok true)
  )
)

;; Read-only functions

(define-read-only (get-property (property-id uint))
  (map-get? properties { property-id: property-id })
)

(define-read-only (get-snow-event (event-id uint))
  (map-get? snow-events { event-id: event-id })
)

(define-read-only (get-violation (violation-id uint))
  (map-get? violations { violation-id: violation-id })
)

(define-read-only (get-removal (removal-id uint))
  (map-get? municipal-removals { removal-id: removal-id })
)

(define-read-only (get-property-balance (property-id uint))
  (map-get? property-balances { property-id: property-id })
)

(define-read-only (get-incident (incident-id uint))
  (map-get? incidents { incident-id: incident-id })
)

(define-read-only (get-owner-property-count (owner principal))
  (default-to { count: u0 } (map-get? owner-property-count { owner: owner }))
)

(define-read-only (get-owner-property-by-index (owner principal) (index uint))
  (map-get? owner-properties { owner: owner, property-index: index })
)

(define-read-only (is-officer-authorized (officer principal))
  (match (map-get? enforcement-officers { officer: officer })
    auth (get is-active auth)
    false
  )
)

(define-read-only (get-total-properties)
  (ok (var-get property-id-nonce))
)

(define-read-only (get-total-events)
  (ok (var-get event-id-nonce))
)

(define-read-only (get-total-violations)
  (ok (var-get violation-id-nonce))
)

