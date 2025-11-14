;; School Performance Tracker
;; A decentralized platform for parent associations to vote and track school improvements

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-input (err u104))
(define-constant err-already-voted (err u105))
(define-constant err-voting-closed (err u106))
(define-constant err-not-member (err u107))
(define-constant err-insufficient-quorum (err u108))
(define-constant err-proposal-not-active (err u109))
(define-constant err-school-inactive (err u110))
(define-constant err-invalid-status (err u111))
(define-constant err-budget-exceeded (err u112))

;; Data Variables
(define-data-var next-school-id uint u1)
(define-data-var next-proposal-id uint u1)
(define-data-var next-performance-id uint u1)
(define-data-var next-milestone-id uint u1)
(define-data-var total-members uint u0)
(define-data-var voting-period uint u1440) ;; blocks (~10 days)
(define-data-var quorum-percentage uint u30) ;; 30%

;; Membership tiers
(define-constant tier-basic u1)
(define-constant tier-standard u2)
(define-constant tier-premium u3)

;; Proposal status
(define-constant status-pending u1)
(define-constant status-active u2)
(define-constant status-approved u3)
(define-constant status-rejected u4)
(define-constant status-completed u5)
(define-constant status-cancelled u6)

;; Data Maps
(define-map schools
  uint
  {
    name: (string-ascii 100),
    district: (string-ascii 50),
    registered-at: uint,
    active: bool,
    total-budget: uint,
    spent-budget: uint,
    average-performance: uint
  }
)

(define-map members
  principal
  {
    joined-at: uint,
    tier: uint,
    voting-power: uint,
    reputation: uint,
    proposals-created: uint,
    votes-cast: uint,
    active: bool
  }
)

(define-map proposals
  uint
  {
    school-id: uint,
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    budget-required: uint,
    votes-for: uint,
    votes-against: uint,
    status: uint,
    created-at: uint,
    voting-ends-at: uint,
    executed-at: (optional uint)
  }
)

(define-map votes
  { proposal-id: uint, voter: principal }
  { vote: bool, voting-power: uint, voted-at: uint }
)

(define-map performance-records
  uint
  {
    school-id: uint,
    metric-type: (string-ascii 50),
    value: uint,
    recorded-by: principal,
    recorded-at: uint,
    notes: (string-ascii 200)
  }
)

(define-map milestones
  uint
  {
    proposal-id: uint,
    description: (string-ascii 200),
    target-date: uint,
    completed: bool,
    completed-at: (optional uint),
    verified-by: (optional principal)
  }
)

(define-map school-performance-history
  { school-id: uint, metric-type: (string-ascii 50) }
  { count: uint, total-value: uint, latest-value: uint }
)

(define-map member-delegations
  principal
  { delegate: (optional principal), delegated-at: (optional uint) }
)

;; Public Functions

;; School Management
(define-public (register-school (name (string-ascii 100)) (district (string-ascii 50)))
  (let
    (
      (school-id (var-get next-school-id))
      (current-height stacks-block-height)
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> (len name) u0) err-invalid-input)
    (map-set schools school-id
      {
        name: name,
        district: district,
        registered-at: current-height,
        active: true,
        total-budget: u0,
        spent-budget: u0,
        average-performance: u0
      }
    )
    (var-set next-school-id (+ school-id u1))
    (ok school-id)
  )
)

(define-public (update-school-status (school-id uint) (active bool))
  (let
    (
      (school (unwrap! (map-get? schools school-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set schools school-id (merge school { active: active }))
    (ok true)
  )
)

;; Member Management
(define-public (join-association)
  (let
    (
      (existing-member (map-get? members tx-sender))
      (current-height stacks-block-height)
    )
    (asserts! (is-none existing-member) err-already-exists)
    (map-set members tx-sender
      {
        joined-at: current-height,
        tier: tier-basic,
        voting-power: u1,
        reputation: u100,
        proposals-created: u0,
        votes-cast: u0,
        active: true
      }
    )
    (var-set total-members (+ (var-get total-members) u1))
    (ok true)
  )
)

(define-public (upgrade-membership (new-tier uint))
  (let
    (
      (member (unwrap! (map-get? members tx-sender) err-not-member))
      (new-voting-power (if (is-eq new-tier tier-premium) u3 
                          (if (is-eq new-tier tier-standard) u2 u1)))
    )
    (asserts! (get active member) err-unauthorized)
    (asserts! (or (is-eq new-tier tier-basic) 
                  (is-eq new-tier tier-standard) 
                  (is-eq new-tier tier-premium)) err-invalid-input)
    (map-set members tx-sender (merge member 
      { 
        tier: new-tier, 
        voting-power: new-voting-power 
      }
    ))
    (ok true)
  )
)

(define-public (delegate-vote (delegate principal))
  (let
    (
      (member (unwrap! (map-get? members tx-sender) err-not-member))
      (delegate-member (unwrap! (map-get? members delegate) err-not-member))
      (current-height stacks-block-height)
    )
    (asserts! (get active member) err-unauthorized)
    (asserts! (get active delegate-member) err-unauthorized)
    (asserts! (not (is-eq tx-sender delegate)) err-invalid-input)
    (map-set member-delegations tx-sender
      {
        delegate: (some delegate),
        delegated-at: (some current-height)
      }
    )
    (ok true)
  )
)

(define-public (revoke-delegation)
  (let
    (
      (member (unwrap! (map-get? members tx-sender) err-not-member))
    )
    (map-set member-delegations tx-sender
      {
        delegate: none,
        delegated-at: none
      }
    )
    (ok true)
  )
)

;; Proposal Management
(define-public (create-proposal 
  (school-id uint) 
  (title (string-ascii 100)) 
  (description (string-ascii 500))
  (budget-required uint))
  (let
    (
      (proposal-id (var-get next-proposal-id))
      (member (unwrap! (map-get? members tx-sender) err-not-member))
      (school (unwrap! (map-get? schools school-id) err-not-found))
      (current-height stacks-block-height)
    )
    (asserts! (get active member) err-unauthorized)
    (asserts! (get active school) err-school-inactive)
    (asserts! (> (len title) u0) err-invalid-input)
    (asserts! (> budget-required u0) err-invalid-input)
    (map-set proposals proposal-id
      {
        school-id: school-id,
        proposer: tx-sender,
        title: title,
        description: description,
        budget-required: budget-required,
        votes-for: u0,
        votes-against: u0,
        status: status-active,
        created-at: current-height,
        voting-ends-at: (+ current-height (var-get voting-period)),
        executed-at: none
      }
    )
    (map-set members tx-sender (merge member 
      { 
        proposals-created: (+ (get proposals-created member) u1),
        reputation: (+ (get reputation member) u5)
      }
    ))
    (var-set next-proposal-id (+ proposal-id u1))
    (ok proposal-id)
  )
)

(define-public (vote-on-proposal (proposal-id uint) (vote-for bool))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) err-not-found))
      (member (unwrap! (map-get? members tx-sender) err-not-member))
      (voting-power (get voting-power member))
      (existing-vote (map-get? votes { proposal-id: proposal-id, voter: tx-sender }))
      (current-height stacks-block-height)
    )
    (asserts! (get active member) err-unauthorized)
    (asserts! (is-eq (get status proposal) status-active) err-proposal-not-active)
    (asserts! (<= current-height (get voting-ends-at proposal)) err-voting-closed)
    (asserts! (is-none existing-vote) err-already-voted)
    (map-set votes { proposal-id: proposal-id, voter: tx-sender }
      {
        vote: vote-for,
        voting-power: voting-power,
        voted-at: current-height
      }
    )
    (map-set proposals proposal-id (merge proposal
      {
        votes-for: (if vote-for (+ (get votes-for proposal) voting-power) (get votes-for proposal)),
        votes-against: (if vote-for (get votes-against proposal) (+ (get votes-against proposal) voting-power))
      }
    ))
    (map-set members tx-sender (merge member
      {
        votes-cast: (+ (get votes-cast member) u1),
        reputation: (+ (get reputation member) u1)
      }
    ))
    (ok true)
  )
)

(define-public (finalize-proposal (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) err-not-found))
      (school (unwrap! (map-get? schools (get school-id proposal)) err-not-found))
      (total-votes (+ (get votes-for proposal) (get votes-against proposal)))
      (required-quorum (/ (* (var-get total-members) (var-get quorum-percentage)) u100))
      (approved (and (>= total-votes required-quorum) (> (get votes-for proposal) (get votes-against proposal))))
      (new-status (if approved status-approved status-rejected))
      (current-height stacks-block-height)
    )
    (asserts! (is-eq (get status proposal) status-active) err-invalid-status)
    (asserts! (> current-height (get voting-ends-at proposal)) err-voting-closed)
    (let
      (
        (result (if approved
          (begin
            (asserts! (<= (+ (get spent-budget school) (get budget-required proposal)) 
                         (get total-budget school)) err-budget-exceeded)
            (map-set schools (get school-id proposal) (merge school
              {
                spent-budget: (+ (get spent-budget school) (get budget-required proposal))
              }
            ))
            true
          )
          true
        ))
      )
      (map-set proposals proposal-id (merge proposal
        {
          status: new-status,
          executed-at: (some current-height)
        }
      ))
      (ok approved)
    )
  )
)

(define-public (complete-proposal (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) err-not-found))
    )
    (asserts! (is-eq (get proposer proposal) tx-sender) err-unauthorized)
    (asserts! (is-eq (get status proposal) status-approved) err-invalid-status)
    (map-set proposals proposal-id (merge proposal { status: status-completed }))
    (ok true)
  )
)

;; Performance Tracking
(define-public (record-performance 
  (school-id uint) 
  (metric-type (string-ascii 50)) 
  (value uint)
  (notes (string-ascii 200)))
  (let
    (
      (performance-id (var-get next-performance-id))
      (school (unwrap! (map-get? schools school-id) err-not-found))
      (member (unwrap! (map-get? members tx-sender) err-not-member))
      (history-key { school-id: school-id, metric-type: metric-type })
      (existing-history (default-to 
        { count: u0, total-value: u0, latest-value: u0 }
        (map-get? school-performance-history history-key)))
      (current-height stacks-block-height)
    )
    (asserts! (get active school) err-school-inactive)
    (asserts! (get active member) err-unauthorized)
    (asserts! (<= value u100) err-invalid-input)
    (map-set performance-records performance-id
      {
        school-id: school-id,
        metric-type: metric-type,
        value: value,
        recorded-by: tx-sender,
        recorded-at: current-height,
        notes: notes
      }
    )
    (map-set school-performance-history history-key
      {
        count: (+ (get count existing-history) u1),
        total-value: (+ (get total-value existing-history) value),
        latest-value: value
      }
    )
    (var-set next-performance-id (+ performance-id u1))
    (ok performance-id)
  )
)

;; Milestone Management
(define-public (add-milestone 
  (proposal-id uint) 
  (description (string-ascii 200)) 
  (target-date uint))
  (let
    (
      (milestone-id (var-get next-milestone-id))
      (proposal (unwrap! (map-get? proposals proposal-id) err-not-found))
      (current-height stacks-block-height)
    )
    (asserts! (is-eq (get proposer proposal) tx-sender) err-unauthorized)
    (asserts! (> target-date current-height) err-invalid-input)
    (map-set milestones milestone-id
      {
        proposal-id: proposal-id,
        description: description,
        target-date: target-date,
        completed: false,
        completed-at: none,
        verified-by: none
      }
    )
    (var-set next-milestone-id (+ milestone-id u1))
    (ok milestone-id)
  )
)

(define-public (complete-milestone (milestone-id uint))
  (let
    (
      (milestone (unwrap! (map-get? milestones milestone-id) err-not-found))
      (proposal (unwrap! (map-get? proposals (get proposal-id milestone)) err-not-found))
      (member (unwrap! (map-get? members tx-sender) err-not-member))
      (current-height stacks-block-height)
    )
    (asserts! (get active member) err-unauthorized)
    (asserts! (not (get completed milestone)) err-invalid-status)
    (map-set milestones milestone-id (merge milestone
      {
        completed: true,
        completed-at: (some current-height),
        verified-by: (some tx-sender)
      }
    ))
    (ok true)
  )
)

;; Budget Management
(define-public (allocate-budget (school-id uint) (amount uint))
  (let
    (
      (school (unwrap! (map-get? schools school-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set schools school-id (merge school
      {
        total-budget: (+ (get total-budget school) amount)
      }
    ))
    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-school (school-id uint))
  (ok (unwrap! (map-get? schools school-id) err-not-found))
)

(define-read-only (get-member (member-principal principal))
  (ok (unwrap! (map-get? members member-principal) err-not-found))
)

(define-read-only (get-proposal (proposal-id uint))
  (ok (unwrap! (map-get? proposals proposal-id) err-not-found))
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (ok (map-get? votes { proposal-id: proposal-id, voter: voter }))
)

(define-read-only (get-performance-record (performance-id uint))
  (ok (unwrap! (map-get? performance-records performance-id) err-not-found))
)

(define-read-only (get-milestone (milestone-id uint))
  (ok (unwrap! (map-get? milestones milestone-id) err-not-found))
)

(define-read-only (get-performance-history (school-id uint) (metric-type (string-ascii 50)))
  (ok (map-get? school-performance-history { school-id: school-id, metric-type: metric-type }))
)

(define-read-only (get-delegation (member-principal principal))
  (ok (map-get? member-delegations member-principal))
)

(define-read-only (get-total-members)
  (ok (var-get total-members))
)

(define-read-only (get-voting-period)
  (ok (var-get voting-period))
)

(define-read-only (get-quorum-percentage)
  (ok (var-get quorum-percentage))
)

(define-read-only (calculate-average-performance (school-id uint) (metric-type (string-ascii 50)))
  (let
    (
      (history (map-get? school-performance-history { school-id: school-id, metric-type: metric-type }))
    )
    (match history
      record-data (ok (/ (get total-value record-data) (get count record-data)))
      (ok u0)
    )
  )
)

(define-read-only (get-proposal-result (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) err-not-found))
      (total-votes (+ (get votes-for proposal) (get votes-against proposal)))
    )
    (ok {
      votes-for: (get votes-for proposal),
      votes-against: (get votes-against proposal),
      total-votes: total-votes,
      status: (get status proposal)
    })
  )
)

(define-read-only (is-member (check-principal principal))
  (ok (is-some (map-get? members check-principal)))
)

(define-read-only (has-voted (proposal-id uint) (voter principal))
  (ok (is-some (map-get? votes { proposal-id: proposal-id, voter: voter })))
)

(define-read-only (get-school-budget-status (school-id uint))
  (let
    (
      (school (unwrap! (map-get? schools school-id) err-not-found))
    )
    (ok {
      total-budget: (get total-budget school),
      spent-budget: (get spent-budget school),
      available-budget: (- (get total-budget school) (get spent-budget school))
    })
  )
)

;; title: school-performance-tracker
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

