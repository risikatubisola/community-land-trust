;; Community Land Trust Smart Contract
;; Records land ownership, manages governance voting, tracks improvements, and handles lease agreements

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-unauthorized (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-voting-closed (err u104))
(define-constant err-already-voted (err u105))
(define-constant err-lease-active (err u106))

;; Data Variables
(define-data-var parcel-nonce uint u0)
(define-data-var proposal-nonce uint u0)
(define-data-var lease-nonce uint u0)
(define-data-var improvement-nonce uint u0)
(define-data-var member-count uint u0)

;; Data Maps

;; Land parcels
(define-map parcels
  { parcel-id: uint }
  {
    identifier: (string-ascii 50),
    description: (string-ascii 500),
    size-sqm: uint,
    registered-at: uint,
    current-lease: (optional uint),
    total-improvements: uint,
    active: bool
  }
)

;; Community members
(define-map members
  { member: principal }
  {
    joined-at: uint,
    voting-power: uint,
    proposals-created: uint,
    votes-cast: uint,
    active: bool
  }
)

;; Governance proposals
(define-map proposals
  { proposal-id: uint }
  {
    title: (string-ascii 100),
    description: (string-ascii 500),
    proposer: principal,
    created-at: uint,
    voting-ends-at: uint,
    votes-for: uint,
    votes-against: uint,
    executed: bool,
    parcel-id: (optional uint)
  }
)

;; Voting records
(define-map votes
  { proposal-id: uint, voter: principal }
  { vote: bool, voting-power: uint }
)

;; Lease agreements
(define-map leases
  { lease-id: uint }
  {
    parcel-id: uint,
    lessee: principal,
    monthly-rent: uint,
    start-block: uint,
    end-block: uint,
    active: bool,
    total-paid: uint
  }
)

;; Land improvements
(define-map improvements
  { improvement-id: uint }
  {
    parcel-id: uint,
    description: (string-ascii 500),
    cost: uint,
    completed-by: principal,
    completed-at: uint
  }
)

;; Public Functions

;; Register land parcel
(define-public (register-parcel
  (identifier (string-ascii 50))
  (description (string-ascii 500))
  (size-sqm uint)
)
  (let
    (
      (new-parcel-id (+ (var-get parcel-nonce) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
    (asserts! (> size-sqm u0) err-invalid-input)
    
    (map-set parcels
      { parcel-id: new-parcel-id }
      {
        identifier: identifier,
        description: description,
        size-sqm: size-sqm,
        registered-at: block-height,
        current-lease: none,
        total-improvements: u0,
        active: true
      }
    )
    
    (var-set parcel-nonce new-parcel-id)
    (ok new-parcel-id)
  )
)

;; Register community member
(define-public (register-member)
  (let
    (
      (existing-member (map-get? members { member: tx-sender }))
    )
    (asserts! (is-none existing-member) err-already-exists)
    
    (map-set members
      { member: tx-sender }
      {
        joined-at: block-height,
        voting-power: u1,
        proposals-created: u0,
        votes-cast: u0,
        active: true
      }
    )
    
    (var-set member-count (+ (var-get member-count) u1))
    (ok true)
  )
)

;; Create governance proposal
(define-public (create-proposal
  (title (string-ascii 100))
  (description (string-ascii 500))
  (voting-duration uint)
  (parcel-id (optional uint))
)
  (let
    (
      (member (unwrap! (map-get? members { member: tx-sender }) err-unauthorized))
      (new-proposal-id (+ (var-get proposal-nonce) u1))
    )
    (asserts! (get active member) err-unauthorized)
    (asserts! (> voting-duration u0) err-invalid-input)
    
    (map-set proposals
      { proposal-id: new-proposal-id }
      {
        title: title,
        description: description,
        proposer: tx-sender,
        created-at: block-height,
        voting-ends-at: (+ block-height voting-duration),
        votes-for: u0,
        votes-against: u0,
        executed: false,
        parcel-id: parcel-id
      }
    )
    
    (map-set members
      { member: tx-sender }
      (merge member { proposals-created: (+ (get proposals-created member) u1) })
    )
    
    (var-set proposal-nonce new-proposal-id)
    (ok new-proposal-id)
  )
)

;; Vote on proposal
(define-public (vote-on-proposal (proposal-id uint) (vote bool))
  (let
    (
      (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) err-not-found))
      (member (unwrap! (map-get? members { member: tx-sender }) err-unauthorized))
      (existing-vote (map-get? votes { proposal-id: proposal-id, voter: tx-sender }))
    )
    (asserts! (is-none existing-vote) err-already-voted)
    (asserts! (< block-height (get voting-ends-at proposal)) err-voting-closed)
    (asserts! (get active member) err-unauthorized)
    
    (map-set votes
      { proposal-id: proposal-id, voter: tx-sender }
      { vote: vote, voting-power: (get voting-power member) }
    )
    
    (map-set proposals
      { proposal-id: proposal-id }
      (merge proposal {
        votes-for: (if vote (+ (get votes-for proposal) (get voting-power member)) (get votes-for proposal)),
        votes-against: (if vote (get votes-against proposal) (+ (get votes-against proposal) (get voting-power member)))
      })
    )
    
    (map-set members
      { member: tx-sender }
      (merge member { votes-cast: (+ (get votes-cast member) u1) })
    )
    
    (ok true)
  )
)

;; Create lease agreement
(define-public (create-lease
  (parcel-id uint)
  (lessee principal)
  (monthly-rent uint)
  (duration-blocks uint)
)
  (let
    (
      (parcel (unwrap! (map-get? parcels { parcel-id: parcel-id }) err-not-found))
      (new-lease-id (+ (var-get lease-nonce) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
    (asserts! (get active parcel) err-not-found)
    (asserts! (is-none (get current-lease parcel)) err-lease-active)
    (asserts! (> monthly-rent u0) err-invalid-input)
    
    (map-set leases
      { lease-id: new-lease-id }
      {
        parcel-id: parcel-id,
        lessee: lessee,
        monthly-rent: monthly-rent,
        start-block: block-height,
        end-block: (+ block-height duration-blocks),
        active: true,
        total-paid: u0
      }
    )
    
    (map-set parcels
      { parcel-id: parcel-id }
      (merge parcel { current-lease: (some new-lease-id) })
    )
    
    (var-set lease-nonce new-lease-id)
    (ok new-lease-id)
  )
)

;; Record improvement
(define-public (record-improvement
  (parcel-id uint)
  (description (string-ascii 500))
  (cost uint)
)
  (let
    (
      (parcel (unwrap! (map-get? parcels { parcel-id: parcel-id }) err-not-found))
      (new-improvement-id (+ (var-get improvement-nonce) u1))
    )
    (asserts! (get active parcel) err-not-found)
    
    (map-set improvements
      { improvement-id: new-improvement-id }
      {
        parcel-id: parcel-id,
        description: description,
        cost: cost,
        completed-by: tx-sender,
        completed-at: block-height
      }
    )
    
    (map-set parcels
      { parcel-id: parcel-id }
      (merge parcel { total-improvements: (+ (get total-improvements parcel) u1) })
    )
    
    (var-set improvement-nonce new-improvement-id)
    (ok new-improvement-id)
  )
)

;; Execute proposal
(define-public (execute-proposal (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) err-not-found))
    )
    (asserts! (>= block-height (get voting-ends-at proposal)) err-voting-closed)
    (asserts! (not (get executed proposal)) err-already-exists)
    (asserts! (> (get votes-for proposal) (get votes-against proposal)) err-unauthorized)
    
    (map-set proposals
      { proposal-id: proposal-id }
      (merge proposal { executed: true })
    )
    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-parcel (parcel-id uint))
  (ok (map-get? parcels { parcel-id: parcel-id }))
)

(define-read-only (get-member (member principal))
  (ok (map-get? members { member: member }))
)

(define-read-only (get-proposal (proposal-id uint))
  (ok (map-get? proposals { proposal-id: proposal-id }))
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (ok (map-get? votes { proposal-id: proposal-id, voter: voter }))
)

(define-read-only (get-lease (lease-id uint))
  (ok (map-get? leases { lease-id: lease-id }))
)

(define-read-only (get-improvement (improvement-id uint))
  (ok (map-get? improvements { improvement-id: improvement-id }))
)

(define-read-only (get-platform-stats)
  (ok {
    total-parcels: (var-get parcel-nonce),
    total-members: (var-get member-count),
    total-proposals: (var-get proposal-nonce),
    total-leases: (var-get lease-nonce),
    total-improvements: (var-get improvement-nonce)
  })
)


;; title: land-trust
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

