;; NGO Food Distribution Ledger
;; Transparent tracking system for humanitarian aid deliveries

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_ORGANIZATION_NOT_FOUND (err u101))
(define-constant ERR_ORGANIZATION_ALREADY_EXISTS (err u102))
(define-constant ERR_ORGANIZATION_NOT_ACTIVE (err u103))
(define-constant ERR_DISTRIBUTION_NOT_FOUND (err u104))
(define-constant ERR_DISTRIBUTION_ALREADY_EXISTS (err u105))
(define-constant ERR_DISTRIBUTION_CLOSED (err u106))
(define-constant ERR_BENEFICIARY_NOT_FOUND (err u107))
(define-constant ERR_BENEFICIARY_ALREADY_EXISTS (err u108))
(define-constant ERR_BENEFICIARY_NOT_ACTIVE (err u109))
(define-constant ERR_DELIVERY_NOT_FOUND (err u110))
(define-constant ERR_DELIVERY_ALREADY_EXISTS (err u111))
(define-constant ERR_INVALID_QUANTITY (err u112))
(define-constant ERR_INSUFFICIENT_QUANTITY (err u113))
(define-constant ERR_INVALID_COORDINATES (err u114))
(define-constant ERR_INVALID_STATUS (err u115))
(define-constant ERR_DUPLICATE_BENEFICIARY_IN_REGION (err u116))

;; Data Variables
(define-data-var distribution-id-nonce uint u0)
(define-data-var beneficiary-id-nonce uint u0)
(define-data-var delivery-id-nonce uint u0)
(define-data-var total-distributions uint u0)
(define-data-var total-beneficiaries uint u0)
(define-data-var total-deliveries uint u0)
(define-data-var total-quantity-distributed uint u0)

;; Data Maps

;; Organization registry
(define-map organizations
  principal
  {
    name: (string-ascii 100),
    registration-number: (string-ascii 50),
    active: bool,
    total-distributions: uint,
    registered-at: uint
  }
)

;; Distribution records
(define-map distributions
  uint
  {
    organization: principal,
    food-type: (string-ascii 50),
    total-quantity: uint,
    distributed-quantity: uint,
    origin-location: (string-ascii 100),
    destination-region: (string-ascii 100),
    warehouse-arrival-block: uint,
    status: (string-ascii 20),
    created-at: uint,
    closed-at: (optional uint)
  }
)

;; Beneficiary registry
(define-map beneficiaries
  uint
  {
    identity-hash: (buff 32),
    region: (string-ascii 100),
    registered-by: principal,
    active: bool,
    total-deliveries-received: uint,
    total-quantity-received: uint,
    registered-at: uint
  }
)

;; Regional beneficiary tracker (prevents duplicate enrollments)
(define-map regional-beneficiary-index
  { region: (string-ascii 100), identity-hash: (buff 32) }
  uint
)

;; Delivery records
(define-map deliveries
  uint
  {
    distribution-id: uint,
    beneficiary-id: uint,
    quantity: uint,
    delivery-agent: principal,
    gps-latitude: int,
    gps-longitude: int,
    verification-hash: (buff 32),
    delivered-at: uint
  }
)

;; Distribution to beneficiary delivery tracking
(define-map distribution-beneficiary-deliveries
  { distribution-id: uint, beneficiary-id: uint }
  uint
)

;; Read-only functions

(define-read-only (get-organization (org principal))
  (map-get? organizations org)
)

(define-read-only (get-distribution (distribution-id uint))
  (map-get? distributions distribution-id)
)

(define-read-only (get-beneficiary (beneficiary-id uint))
  (map-get? beneficiaries beneficiary-id)
)

(define-read-only (get-delivery (delivery-id uint))
  (map-get? deliveries delivery-id)
)

(define-read-only (get-beneficiary-by-region-and-hash (region (string-ascii 100)) (identity-hash (buff 32)))
  (map-get? regional-beneficiary-index { region: region, identity-hash: identity-hash })
)

(define-read-only (get-distribution-beneficiary-delivery (distribution-id uint) (beneficiary-id uint))
  (map-get? distribution-beneficiary-deliveries { distribution-id: distribution-id, beneficiary-id: beneficiary-id })
)

(define-read-only (get-contract-stats)
  {
    total-distributions: (var-get total-distributions),
    total-beneficiaries: (var-get total-beneficiaries),
    total-deliveries: (var-get total-deliveries),
    total-quantity-distributed: (var-get total-quantity-distributed)
  }
)

(define-read-only (get-distribution-progress (distribution-id uint))
  (match (map-get? distributions distribution-id)
    distribution-data
      (ok {
        total-quantity: (get total-quantity distribution-data),
        distributed-quantity: (get distributed-quantity distribution-data),
        remaining-quantity: (- (get total-quantity distribution-data) (get distributed-quantity distribution-data)),
        completion-percentage: (/ (* (get distributed-quantity distribution-data) u100) (get total-quantity distribution-data)),
        status: (get status distribution-data)
      })
    ERR_DISTRIBUTION_NOT_FOUND
  )
)

(define-read-only (is-organization-authorized (org principal))
  (match (map-get? organizations org)
    org-data (get active org-data)
    false
  )
)

;; Public functions

(define-public (register-organization (name (string-ascii 100)) (registration-number (string-ascii 50)))
  (let
    (
      (caller tx-sender)
    )
    (asserts! (is-none (map-get? organizations caller)) ERR_ORGANIZATION_ALREADY_EXISTS)
    (ok (map-set organizations caller {
      name: name,
      registration-number: registration-number,
      active: true,
      total-distributions: u0,
      registered-at: stacks-block-height
    }))
  )
)

(define-public (deactivate-organization (org principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (match (map-get? organizations org)
      org-data
        (ok (map-set organizations org (merge org-data { active: false })))
      ERR_ORGANIZATION_NOT_FOUND
    )
  )
)

(define-public (activate-organization (org principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (match (map-get? organizations org)
      org-data
        (ok (map-set organizations org (merge org-data { active: true })))
      ERR_ORGANIZATION_NOT_FOUND
    )
  )
)

(define-public (create-distribution
  (food-type (string-ascii 50))
  (total-quantity uint)
  (origin-location (string-ascii 100))
  (destination-region (string-ascii 100))
  (warehouse-arrival-block uint))
  (let
    (
      (caller tx-sender)
      (new-distribution-id (+ (var-get distribution-id-nonce) u1))
    )
    (asserts! (> total-quantity u0) ERR_INVALID_QUANTITY)
    (match (map-get? organizations caller)
      org-data
        (begin
          (asserts! (get active org-data) ERR_ORGANIZATION_NOT_ACTIVE)
          (asserts! (is-none (map-get? distributions new-distribution-id)) ERR_DISTRIBUTION_ALREADY_EXISTS)
          (map-set distributions new-distribution-id {
            organization: caller,
            food-type: food-type,
            total-quantity: total-quantity,
            distributed-quantity: u0,
            origin-location: origin-location,
            destination-region: destination-region,
            warehouse-arrival-block: warehouse-arrival-block,
            status: "active",
            created-at: stacks-block-height,
            closed-at: none
          })
          (map-set organizations caller (merge org-data {
            total-distributions: (+ (get total-distributions org-data) u1)
          }))
          (var-set distribution-id-nonce new-distribution-id)
          (var-set total-distributions (+ (var-get total-distributions) u1))
          (ok new-distribution-id)
        )
      ERR_ORGANIZATION_NOT_FOUND
    )
  )
)

(define-public (register-beneficiary
  (identity-hash (buff 32))
  (region (string-ascii 100)))
  (let
    (
      (caller tx-sender)
      (new-beneficiary-id (+ (var-get beneficiary-id-nonce) u1))
    )
    (asserts! (is-organization-authorized caller) ERR_UNAUTHORIZED)
    (asserts! (is-none (map-get? regional-beneficiary-index { region: region, identity-hash: identity-hash }))
      ERR_DUPLICATE_BENEFICIARY_IN_REGION)
    (map-set beneficiaries new-beneficiary-id {
      identity-hash: identity-hash,
      region: region,
      registered-by: caller,
      active: true,
      total-deliveries-received: u0,
      total-quantity-received: u0,
      registered-at: stacks-block-height
    })
    (map-set regional-beneficiary-index { region: region, identity-hash: identity-hash } new-beneficiary-id)
    (var-set beneficiary-id-nonce new-beneficiary-id)
    (var-set total-beneficiaries (+ (var-get total-beneficiaries) u1))
    (ok new-beneficiary-id)
  )
)

(define-public (deactivate-beneficiary (beneficiary-id uint))
  (let
    (
      (caller tx-sender)
    )
    (asserts! (is-organization-authorized caller) ERR_UNAUTHORIZED)
    (match (map-get? beneficiaries beneficiary-id)
      beneficiary-data
        (ok (map-set beneficiaries beneficiary-id (merge beneficiary-data { active: false })))
      ERR_BENEFICIARY_NOT_FOUND
    )
  )
)

(define-public (record-delivery
  (distribution-id uint)
  (beneficiary-id uint)
  (quantity uint)
  (gps-latitude int)
  (gps-longitude int)
  (verification-hash (buff 32)))
  (let
    (
      (caller tx-sender)
      (new-delivery-id (+ (var-get delivery-id-nonce) u1))
    )
    (asserts! (> quantity u0) ERR_INVALID_QUANTITY)
    (asserts! (and (>= gps-latitude -90000000) (<= gps-latitude 90000000)) ERR_INVALID_COORDINATES)
    (asserts! (and (>= gps-longitude -180000000) (<= gps-longitude 180000000)) ERR_INVALID_COORDINATES)
    (match (map-get? distributions distribution-id)
      distribution-data
        (begin
          (asserts! (is-eq (get organization distribution-data) caller) ERR_UNAUTHORIZED)
          (asserts! (is-eq (get status distribution-data) "active") ERR_DISTRIBUTION_CLOSED)
          (asserts! (<= (+ (get distributed-quantity distribution-data) quantity) (get total-quantity distribution-data))
            ERR_INSUFFICIENT_QUANTITY)
          (match (map-get? beneficiaries beneficiary-id)
            beneficiary-data
              (begin
                (asserts! (get active beneficiary-data) ERR_BENEFICIARY_NOT_ACTIVE)
                (asserts! (is-none (map-get? distribution-beneficiary-deliveries
                  { distribution-id: distribution-id, beneficiary-id: beneficiary-id }))
                  ERR_DELIVERY_ALREADY_EXISTS)
                (map-set deliveries new-delivery-id {
                  distribution-id: distribution-id,
                  beneficiary-id: beneficiary-id,
                  quantity: quantity,
                  delivery-agent: caller,
                  gps-latitude: gps-latitude,
                  gps-longitude: gps-longitude,
                  verification-hash: verification-hash,
                  delivered-at: stacks-block-height
                })
                (map-set distribution-beneficiary-deliveries
                  { distribution-id: distribution-id, beneficiary-id: beneficiary-id }
                  new-delivery-id)
                (map-set distributions distribution-id
                  (merge distribution-data {
                    distributed-quantity: (+ (get distributed-quantity distribution-data) quantity)
                  }))
                (map-set beneficiaries beneficiary-id
                  (merge beneficiary-data {
                    total-deliveries-received: (+ (get total-deliveries-received beneficiary-data) u1),
                    total-quantity-received: (+ (get total-quantity-received beneficiary-data) quantity)
                  }))
                (var-set delivery-id-nonce new-delivery-id)
                (var-set total-deliveries (+ (var-get total-deliveries) u1))
                (var-set total-quantity-distributed (+ (var-get total-quantity-distributed) quantity))
                (ok new-delivery-id)
              )
            ERR_BENEFICIARY_NOT_FOUND
          )
        )
      ERR_DISTRIBUTION_NOT_FOUND
    )
  )
)

(define-public (close-distribution (distribution-id uint))
  (let
    (
      (caller tx-sender)
    )
    (match (map-get? distributions distribution-id)
      distribution-data
        (begin
          (asserts! (is-eq (get organization distribution-data) caller) ERR_UNAUTHORIZED)
          (asserts! (is-eq (get status distribution-data) "active") ERR_DISTRIBUTION_CLOSED)
          (ok (map-set distributions distribution-id
            (merge distribution-data {
              status: "closed",
              closed-at: (some stacks-block-height)
            })))
        )
      ERR_DISTRIBUTION_NOT_FOUND
    )
  )
)

(define-public (reopen-distribution (distribution-id uint))
  (let
    (
      (caller tx-sender)
    )
    (match (map-get? distributions distribution-id)
      distribution-data
        (begin
          (asserts! (is-eq (get organization distribution-data) caller) ERR_UNAUTHORIZED)
          (asserts! (is-eq (get status distribution-data) "closed") ERR_INVALID_STATUS)
          (ok (map-set distributions distribution-id
            (merge distribution-data {
              status: "active",
              closed-at: none
            })))
        )
      ERR_DISTRIBUTION_NOT_FOUND
    )
  )
)

;; title: food-distribution-ledger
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

