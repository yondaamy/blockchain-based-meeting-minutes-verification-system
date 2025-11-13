;; title: approval-verification-contract
;; version: 1.0.0
;; summary: Smart contract to validate signatures or votes associated with decisions
;; description: This contract manages resolution proposals, voting workflows, signature
;;              verification, and provides transparent approval tracking for governance.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u400))
(define-constant err-not-found (err u401))
(define-constant err-unauthorized (err u402))
(define-constant err-invalid-status (err u403))
(define-constant err-already-voted (err u404))
(define-constant err-not-eligible (err u405))
(define-constant err-voting-closed (err u406))
(define-constant err-voting-open (err u407))
(define-constant err-quorum-not-met (err u408))
(define-constant err-invalid-vote (err u409))

;; Resolution status codes
(define-constant status-draft u0)
(define-constant status-open u1)
(define-constant status-closed u2)
(define-constant status-approved u3)
(define-constant status-rejected u4)
(define-constant status-cancelled u5)

;; Vote types
(define-constant vote-yes u0)
(define-constant vote-no u1)
(define-constant vote-abstain u2)

;; Voting methods
(define-constant voting-simple-majority u0)
(define-constant voting-supermajority u1)  ;; 2/3 required
(define-constant voting-unanimous u2)

;; Data Variables
(define-data-var resolution-counter uint u0)
(define-data-var signature-counter uint u0)
(define-data-var contract-paused bool false)

;; Data Maps

;; Resolution/proposal details
(define-map resolutions
  { resolution-id: uint }
  {
    meeting-id: uint,
    proposer: principal,
    title: (string-ascii 256),
    description: (string-ascii 1024),
    voting-method: uint,
    quorum-percentage: uint,
    status: uint,
    votes-yes: uint,
    votes-no: uint,
    votes-abstain: uint,
    total-eligible-voters: uint,
    created-at: uint,
    voting-start: uint,
    voting-end: uint,
    finalized-at: uint,
    document-hash: (string-ascii 64)
  }
)

;; Voter eligibility and votes
(define-map voter-records
  { resolution-id: uint, voter: principal }
  {
    eligible: bool,
    has-voted: bool,
    vote-type: uint,
    vote-weight: uint,
    voted-at: uint,
    signature-hash: (string-ascii 64)
  }
)

;; Digital signatures for approvals
(define-map approval-signatures
  { signature-id: uint }
  {
    resolution-id: uint,
    signer: principal,
    signature-hash: (string-ascii 128),
    signed-at: uint,
    verified: bool
  }
)

;; Voting power assignments (for weighted voting)
(define-map voting-power
  { resolution-id: uint, voter: principal }
  { power: uint }
)

;; Resolution results
(define-map resolution-results
  { resolution-id: uint }
  {
    passed: bool,
    total-votes: uint,
    percentage-yes: uint,
    percentage-no: uint,
    percentage-abstain: uint,
    quorum-met: bool,
    finalized-by: principal,
    finalized-at: uint
  }
)

;; Delegate voting (proxy)
(define-map voting-delegates
  { resolution-id: uint, delegator: principal }
  { delegate: principal, active: bool }
)

;; Public Functions

;; Create a resolution/proposal
(define-public (create-resolution
    (meeting-id uint)
    (title (string-ascii 256))
    (description (string-ascii 1024))
    (voting-method uint)
    (quorum-percentage uint)
    (voting-duration uint)
  )
  (let
    (
      (resolution-id (+ (var-get resolution-counter) u1))
      (current-block stacks-block-height)
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (<= quorum-percentage u100) err-invalid-vote)
    (map-set resolutions
      { resolution-id: resolution-id }
      {
        meeting-id: meeting-id,
        proposer: tx-sender,
        title: title,
        description: description,
        voting-method: voting-method,
        quorum-percentage: quorum-percentage,
        status: status-draft,
        votes-yes: u0,
        votes-no: u0,
        votes-abstain: u0,
        total-eligible-voters: u0,
        created-at: current-block,
        voting-start: u0,
        voting-end: u0,
        finalized-at: u0,
        document-hash: ""
      }
    )
    (var-set resolution-counter resolution-id)
    (ok resolution-id)
  )
)

;; Add eligible voter
(define-public (add-eligible-voter
    (resolution-id uint)
    (voter principal)
    (vote-weight uint)
  )
  (let
    (
      (resolution (unwrap! (map-get? resolutions { resolution-id: resolution-id }) err-not-found))
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (is-eq tx-sender (get proposer resolution)) err-unauthorized)
    (asserts! (is-eq (get status resolution) status-draft) err-voting-open)
    (map-set voter-records
      { resolution-id: resolution-id, voter: voter }
      {
        eligible: true,
        has-voted: false,
        vote-type: u0,
        vote-weight: vote-weight,
        voted-at: u0,
        signature-hash: ""
      }
    )
    (map-set voting-power
      { resolution-id: resolution-id, voter: voter }
      { power: vote-weight }
    )
    (map-set resolutions
      { resolution-id: resolution-id }
      (merge resolution { total-eligible-voters: (+ (get total-eligible-voters resolution) u1) })
    )
    (ok true)
  )
)

;; Open voting period
(define-public (open-voting (resolution-id uint) (duration uint))
  (let
    (
      (resolution (unwrap! (map-get? resolutions { resolution-id: resolution-id }) err-not-found))
      (current-block stacks-block-height)
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (is-eq tx-sender (get proposer resolution)) err-unauthorized)
    (asserts! (is-eq (get status resolution) status-draft) err-invalid-status)
    (asserts! (> (get total-eligible-voters resolution) u0) err-invalid-status)
    (map-set resolutions
      { resolution-id: resolution-id }
      (merge resolution {
        status: status-open,
        voting-start: current-block,
        voting-end: (+ current-block duration)
      })
    )
    (ok true)
  )
)

;; Cast vote
(define-public (cast-vote
    (resolution-id uint)
    (vote-type uint)
    (signature-hash (string-ascii 64))
  )
  (let
    (
      (resolution (unwrap! (map-get? resolutions { resolution-id: resolution-id }) err-not-found))
      (voter-record (unwrap! (map-get? voter-records { resolution-id: resolution-id, voter: tx-sender }) err-not-eligible))
      (vote-weight (get vote-weight voter-record))
      (current-block stacks-block-height)
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (is-eq (get status resolution) status-open) err-voting-closed)
    (asserts! (<= current-block (get voting-end resolution)) err-voting-closed)
    (asserts! (get eligible voter-record) err-not-eligible)
    (asserts! (not (get has-voted voter-record)) err-already-voted)
    (asserts! (<= vote-type vote-abstain) err-invalid-vote)
    
    ;; Update voter record
    (map-set voter-records
      { resolution-id: resolution-id, voter: tx-sender }
      (merge voter-record {
        has-voted: true,
        vote-type: vote-type,
        voted-at: current-block,
        signature-hash: signature-hash
      })
    )
    
    ;; Update vote counts
    (map-set resolutions
      { resolution-id: resolution-id }
      (merge resolution {
        votes-yes: (if (is-eq vote-type vote-yes) (+ (get votes-yes resolution) vote-weight) (get votes-yes resolution)),
        votes-no: (if (is-eq vote-type vote-no) (+ (get votes-no resolution) vote-weight) (get votes-no resolution)),
        votes-abstain: (if (is-eq vote-type vote-abstain) (+ (get votes-abstain resolution) vote-weight) (get votes-abstain resolution))
      })
    )
    (ok true)
  )
)

;; Delegate vote to another voter
(define-public (delegate-vote (resolution-id uint) (delegate principal))
  (let
    (
      (resolution (unwrap! (map-get? resolutions { resolution-id: resolution-id }) err-not-found))
      (voter-record (unwrap! (map-get? voter-records { resolution-id: resolution-id, voter: tx-sender }) err-not-eligible))
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (is-eq (get status resolution) status-open) err-voting-closed)
    (asserts! (get eligible voter-record) err-not-eligible)
    (asserts! (not (get has-voted voter-record)) err-already-voted)
    (map-set voting-delegates
      { resolution-id: resolution-id, delegator: tx-sender }
      { delegate: delegate, active: true }
    )
    (ok true)
  )
)

;; Vote on behalf of delegator
(define-public (vote-as-delegate
    (resolution-id uint)
    (delegator principal)
    (vote-type uint)
    (signature-hash (string-ascii 64))
  )
  (let
    (
      (resolution (unwrap! (map-get? resolutions { resolution-id: resolution-id }) err-not-found))
      (delegation (unwrap! (map-get? voting-delegates { resolution-id: resolution-id, delegator: delegator }) err-unauthorized))
      (voter-record (unwrap! (map-get? voter-records { resolution-id: resolution-id, voter: delegator }) err-not-eligible))
      (vote-weight (get vote-weight voter-record))
      (current-block stacks-block-height)
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (is-eq tx-sender (get delegate delegation)) err-unauthorized)
    (asserts! (get active delegation) err-unauthorized)
    (asserts! (is-eq (get status resolution) status-open) err-voting-closed)
    (asserts! (not (get has-voted voter-record)) err-already-voted)
    
    ;; Update voter record for delegator
    (map-set voter-records
      { resolution-id: resolution-id, voter: delegator }
      (merge voter-record {
        has-voted: true,
        vote-type: vote-type,
        voted-at: current-block,
        signature-hash: signature-hash
      })
    )
    
    ;; Update vote counts
    (map-set resolutions
      { resolution-id: resolution-id }
      (merge resolution {
        votes-yes: (if (is-eq vote-type vote-yes) (+ (get votes-yes resolution) vote-weight) (get votes-yes resolution)),
        votes-no: (if (is-eq vote-type vote-no) (+ (get votes-no resolution) vote-weight) (get votes-no resolution)),
        votes-abstain: (if (is-eq vote-type vote-abstain) (+ (get votes-abstain resolution) vote-weight) (get votes-abstain resolution))
      })
    )
    (ok true)
  )
)

;; Close voting and finalize results
(define-public (finalize-resolution (resolution-id uint))
  (let
    (
      (resolution (unwrap! (map-get? resolutions { resolution-id: resolution-id }) err-not-found))
      (current-block stacks-block-height)
      (total-votes (+ (+ (get votes-yes resolution) (get votes-no resolution)) (get votes-abstain resolution)))
      (total-weighted-votes (+ (get votes-yes resolution) (get votes-no resolution)))
      (quorum-threshold (/ (* (get total-eligible-voters resolution) (get quorum-percentage resolution)) u100))
      (quorum-met (>= (get votes-yes resolution) quorum-threshold))
      (percentage-yes (if (> total-weighted-votes u0) (/ (* (get votes-yes resolution) u100) total-weighted-votes) u0))
      (percentage-no (if (> total-weighted-votes u0) (/ (* (get votes-no resolution) u100) total-weighted-votes) u0))
      (passed (if (is-eq (get voting-method resolution) voting-simple-majority)
                  (> (get votes-yes resolution) (get votes-no resolution))
                  (if (is-eq (get voting-method resolution) voting-supermajority)
                      (>= percentage-yes u67)  ;; 67% for 2/3 majority
                      (and (> (get votes-yes resolution) u0) (is-eq (get votes-no resolution) u0))  ;; unanimous
                  )
              ))
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (or 
      (is-eq tx-sender (get proposer resolution))
      (is-eq tx-sender contract-owner)
    ) err-unauthorized)
    (asserts! (is-eq (get status resolution) status-open) err-invalid-status)
    (asserts! (>= current-block (get voting-end resolution)) err-voting-open)
    
    ;; Update resolution status
    (map-set resolutions
      { resolution-id: resolution-id }
      (merge resolution {
        status: (if (and passed quorum-met) status-approved status-rejected),
        finalized-at: current-block
      })
    )
    
    ;; Store results
    (map-set resolution-results
      { resolution-id: resolution-id }
      {
        passed: (and passed quorum-met),
        total-votes: total-votes,
        percentage-yes: percentage-yes,
        percentage-no: percentage-no,
        percentage-abstain: (if (> total-votes u0) (/ (* (get votes-abstain resolution) u100) total-votes) u0),
        quorum-met: quorum-met,
        finalized-by: tx-sender,
        finalized-at: current-block
      }
    )
    (ok (and passed quorum-met))
  )
)

;; Record approval signature
(define-public (record-signature
    (resolution-id uint)
    (signature-hash (string-ascii 128))
  )
  (let
    (
      (resolution (unwrap! (map-get? resolutions { resolution-id: resolution-id }) err-not-found))
      (voter-record (map-get? voter-records { resolution-id: resolution-id, voter: tx-sender }))
      (signature-id (+ (var-get signature-counter) u1))
      (current-block stacks-block-height)
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (is-some voter-record) err-not-eligible)
    (map-set approval-signatures
      { signature-id: signature-id }
      {
        resolution-id: resolution-id,
        signer: tx-sender,
        signature-hash: signature-hash,
        signed-at: current-block,
        verified: true
      }
    )
    (var-set signature-counter signature-id)
    (ok signature-id)
  )
)

;; Cancel resolution
(define-public (cancel-resolution (resolution-id uint))
  (let
    (
      (resolution (unwrap! (map-get? resolutions { resolution-id: resolution-id }) err-not-found))
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (is-eq tx-sender (get proposer resolution)) err-unauthorized)
    (asserts! (not (is-eq (get status resolution) status-closed)) err-invalid-status)
    (map-set resolutions
      { resolution-id: resolution-id }
      (merge resolution { status: status-cancelled })
    )
    (ok true)
  )
)

;; Pause contract (owner only)
(define-public (pause-contract)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused true)
    (ok true)
  )
)

;; Unpause contract (owner only)
(define-public (unpause-contract)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused false)
    (ok true)
  )
)

;; Read-only Functions

;; Get resolution details
(define-read-only (get-resolution (resolution-id uint))
  (map-get? resolutions { resolution-id: resolution-id })
)

;; Get voter record
(define-read-only (get-voter-record (resolution-id uint) (voter principal))
  (map-get? voter-records { resolution-id: resolution-id, voter: voter })
)

;; Get signature
(define-read-only (get-signature (signature-id uint))
  (map-get? approval-signatures { signature-id: signature-id })
)

;; Get resolution results
(define-read-only (get-results (resolution-id uint))
  (map-get? resolution-results { resolution-id: resolution-id })
)

;; Get voting power
(define-read-only (get-voting-power (resolution-id uint) (voter principal))
  (map-get? voting-power { resolution-id: resolution-id, voter: voter })
)

;; Get delegate
(define-read-only (get-delegate (resolution-id uint) (delegator principal))
  (map-get? voting-delegates { resolution-id: resolution-id, delegator: delegator })
)

;; Check if voter is eligible
(define-read-only (is-eligible-voter (resolution-id uint) (voter principal))
  (match (map-get? voter-records { resolution-id: resolution-id, voter: voter })
    record (get eligible record)
    false
  )
)

;; Check if voter has voted
(define-read-only (has-voter-voted (resolution-id uint) (voter principal))
  (match (map-get? voter-records { resolution-id: resolution-id, voter: voter })
    record (get has-voted record)
    false
  )
)

;; Get resolution count
(define-read-only (get-resolution-count)
  (var-get resolution-counter)
)

;; Get signature count
(define-read-only (get-signature-count)
  (var-get signature-counter)
)

;; Check if contract is paused
(define-read-only (is-paused)
  (var-get contract-paused)
)

;; Get contract owner
(define-read-only (get-contract-owner)
  contract-owner
)

