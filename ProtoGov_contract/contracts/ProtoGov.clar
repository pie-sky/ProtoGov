;; title: ProtoGov
;; version: 1.0.0
;; summary: Comprehensive DAO infrastructure for protocol upgrades, treasury management, and multi-stage voting execution
;; description:
;;   ProtoGov is a full-featured DAO governance contract supporting:
;;   - Multi-stage proposal lifecycle (draft -> active -> queued -> executed/defeated/cancelled)
;;   - Treasury management with deposit, spending, and allocation controls
;;   - Delegate-based voting power with token-weighted governance
;;   - Timelocked execution for security
;;   - Emergency veto mechanism for guardians
;;   - Protocol parameter upgrades via governance

;; traits

(define-trait governable-trait
  (
    (execute-upgrade (uint) (response bool uint))
  )
)

;; token definitions

(define-fungible-token gov-token)

;; constants

;; Contract owner / initial deployer
(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED           (err u100))
(define-constant ERR-PROPOSAL-NOT-FOUND       (err u101))
(define-constant ERR-PROPOSAL-NOT-ACTIVE      (err u102))
(define-constant ERR-ALREADY-VOTED            (err u103))
(define-constant ERR-INSUFFICIENT-BALANCE     (err u104))
(define-constant ERR-INVALID-PARAMETER        (err u105))
(define-constant ERR-PROPOSAL-NOT-QUEUED      (err u106))
(define-constant ERR-TIMELOCK-NOT-ELAPSED     (err u107))
(define-constant ERR-TREASURY-INSUFFICIENT    (err u108))
(define-constant ERR-PROPOSAL-EXPIRED         (err u109))
(define-constant ERR-ALREADY-MEMBER           (err u110))
(define-constant ERR-NOT-MEMBER               (err u111))
(define-constant ERR-QUORUM-NOT-MET           (err u112))
(define-constant ERR-PROPOSAL-NOT-DRAFT       (err u113))
(define-constant ERR-EXECUTION-FAILED         (err u114))
(define-constant ERR-GUARDIAN-ONLY            (err u115))
(define-constant ERR-DELEGATE-LOOP            (err u116))

;; Proposal stages
(define-constant STAGE-DRAFT     u0)
(define-constant STAGE-ACTIVE    u1)
(define-constant STAGE-QUEUED    u2)
(define-constant STAGE-EXECUTED  u3)
(define-constant STAGE-DEFEATED  u4)
(define-constant STAGE-CANCELLED u5)
(define-constant STAGE-VETOED    u6)

;; Vote options
(define-constant VOTE-FOR     u1)
(define-constant VOTE-AGAINST u2)
(define-constant VOTE-ABSTAIN u3)

;; Proposal types
(define-constant TYPE-GENERAL  u0)
(define-constant TYPE-TREASURY u1)
(define-constant TYPE-UPGRADE  u2)
(define-constant TYPE-PARAM    u3)

;; data vars

;; Governance parameters (adjustable via TYPE-PARAM proposals)
(define-data-var voting-period          uint u1440)    ;; blocks (~10 days at ~1 block/min)
(define-data-var timelock-period        uint u144)     ;; blocks (~1 day)
(define-data-var quorum-threshold       uint u10)      ;; percentage of total supply (1-100)
(define-data-var approval-threshold     uint u60)      ;; percentage of FOR votes required (1-100)
(define-data-var proposal-bond          uint u1000000) ;; micro-STX bond to create proposal
(define-data-var max-treasury-spend-pct uint u20)      ;; max % of treasury per proposal

;; Counters
(define-data-var proposal-count uint u0)
(define-data-var member-count   uint u0)

;; Treasury balance tracking
(define-data-var treasury-balance uint u0)

;; Guardian address (can veto proposals in queued stage)
(define-data-var guardian principal CONTRACT-OWNER)

;; Total governance tokens minted
(define-data-var total-minted uint u0)

;; data maps

;; Core proposal storage
(define-map proposals
  uint
  {
    id:            uint,
    proposer:      principal,
    title:         (string-ascii 100),
    description:   (string-utf8 500),
    proposal-type: uint,
    stage:         uint,
    created-at:    uint,
    voting-start:  uint,
    voting-end:    uint,
    queue-start:   uint,
    executed-at:   uint,
    votes-for:     uint,
    votes-against: uint,
    votes-abstain: uint,
    treasury-recipient: (optional principal),
    treasury-amount:    (optional uint),
    param-key:          (optional (string-ascii 50)),
    param-value:        (optional uint),
    bond-amount:        uint
  }
)

;; Track which addresses have voted on which proposals
(define-map votes
  { proposal-id: uint, voter: principal }
  {
    option:       uint,
    voting-power: uint,
    block-height: uint
  }
)

;; DAO membership registry
(define-map members
  principal
  {
    joined-at:   uint,
    is-guardian: bool,
    is-active:   bool
  }
)

;; Delegation: who has delegated their votes to whom
(define-map delegations
  principal  ;; delegator
  principal  ;; delegate
)

;; Delegated voting power accumulator
(define-map delegated-power
  principal  ;; delegate
  uint       ;; total power delegated to them
)

;; Treasury spending history
(define-map treasury-disbursements
  uint  ;; proposal-id
  {
    recipient:   principal,
    amount:      uint,
    executed-at: uint
  }
)

;; private functions

;; Get effective voting power of a principal (own balance + delegated, minus delegated-away)
(define-private (get-voting-power (who principal))
  (let (
    (own-balance   (ft-get-balance gov-token who))
    (delegated-to  (default-to u0 (map-get? delegated-power who)))
    (has-delegated (is-some (map-get? delegations who)))
  )
    (if has-delegated
      delegated-to
      (+ own-balance delegated-to)
    )
  )
)

;; Check if a proposal's voting period is currently active
(define-private (is-voting-active (proposal-id uint))
  (match (map-get? proposals proposal-id)
    prop (and
           (is-eq (get stage prop) STAGE-ACTIVE)
           (>= stacks-block-height (get voting-start prop))
           (<= stacks-block-height (get voting-end prop))
         )
    false
  )
)

;; Determine if a proposal passes based on current votes
(define-private (proposal-passes (proposal-id uint))
  (match (map-get? proposals proposal-id)
    prop
    (let (
      (total-for     (get votes-for prop))
      (total-against (get votes-against prop))
      (total-votes   (+ total-for (+ total-against (get votes-abstain prop))))
      (supply        (ft-get-supply gov-token))
      (quorum-amt    (/ (* supply (var-get quorum-threshold)) u100))
      (approval-pct  (var-get approval-threshold))
    )
      (and
        (>= total-votes quorum-amt)
        (if (> (+ total-for total-against) u0)
          (>= (* total-for u100) (* (+ total-for total-against) approval-pct))
          false
        )
      )
    )
    false
  )
)

;; Apply a governance parameter change by key
(define-private (apply-param-change (param-key (string-ascii 50)) (param-value uint))
  (if (is-eq param-key "voting-period")
    (begin
      (asserts! (and (>= param-value u144) (<= param-value u20160)) ERR-INVALID-PARAMETER)
      (var-set voting-period param-value)
      (ok true)
    )
    (if (is-eq param-key "timelock-period")
      (begin
        (asserts! (and (>= param-value u10) (<= param-value u2880)) ERR-INVALID-PARAMETER)
        (var-set timelock-period param-value)
        (ok true)
      )
      (if (is-eq param-key "quorum-threshold")
        (begin
          (asserts! (and (>= param-value u1) (<= param-value u100)) ERR-INVALID-PARAMETER)
          (var-set quorum-threshold param-value)
          (ok true)
        )
        (if (is-eq param-key "approval-threshold")
          (begin
            (asserts! (and (>= param-value u1) (<= param-value u100)) ERR-INVALID-PARAMETER)
            (var-set approval-threshold param-value)
            (ok true)
          )
          (if (is-eq param-key "proposal-bond")
            (begin
              (var-set proposal-bond param-value)
              (ok true)
            )
            (if (is-eq param-key "max-treasury-spend-pct")
              (begin
                (asserts! (and (>= param-value u1) (<= param-value u100)) ERR-INVALID-PARAMETER)
                (var-set max-treasury-spend-pct param-value)
                (ok true)
              )
              ERR-INVALID-PARAMETER
            )
          )
        )
      )
    )
  )
)

;; public functions

;; ------------------------------------------------------------
;; MEMBERSHIP
;; ------------------------------------------------------------

;; Join the DAO (open membership)
(define-public (join-dao)
  (begin
    (asserts! (is-none (map-get? members tx-sender)) ERR-ALREADY-MEMBER)
    (map-set members tx-sender {
      joined-at:   stacks-block-height,
      is-guardian: false,
      is-active:   true
    })
    (var-set member-count (+ (var-get member-count) u1))
    (ok true)
  )
)

;; Set the guardian address (owner-only)
(define-public (set-guardian (new-guardian principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set guardian new-guardian)
    (ok true)
  )
)

;; ------------------------------------------------------------
;; TOKEN MANAGEMENT
;; ------------------------------------------------------------

;; Mint governance tokens - contract owner bootstrap only
(define-public (mint-tokens (amount uint) (recipient principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-PARAMETER)
    (try! (ft-mint? gov-token amount recipient))
    (var-set total-minted (+ (var-get total-minted) amount))
    (ok true)
  )
)

;; Transfer governance tokens
(define-public (transfer-tokens (amount uint) (sender principal) (recipient principal))
  (begin
    (asserts! (is-eq tx-sender sender) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-PARAMETER)
    (ft-transfer? gov-token amount sender recipient)
  )
)

;; ------------------------------------------------------------
;; DELEGATION
;; ------------------------------------------------------------

;; Delegate your voting power to another address
(define-public (delegate (delegate-to principal))
  (let (
    (delegator   tx-sender)
    (own-balance (ft-get-balance gov-token delegator))
  )
    (asserts! (not (is-eq delegator delegate-to)) ERR-DELEGATE-LOOP)
    ;; Remove power from old delegate if one exists
    (match (map-get? delegations delegator)
      old-delegate
      (map-set delegated-power old-delegate
        (let ((current (default-to u0 (map-get? delegated-power old-delegate))))
          (if (>= current own-balance) (- current own-balance) u0)
        )
      )
      true
    )
    ;; Record new delegation
    (map-set delegations delegator delegate-to)
    ;; Add own tokens to new delegate's power
    (map-set delegated-power delegate-to
      (+ (default-to u0 (map-get? delegated-power delegate-to)) own-balance)
    )
    (ok true)
  )
)

;; Remove delegation and reclaim voting power
(define-public (undelegate)
  (let (
    (delegator   tx-sender)
    (own-balance (ft-get-balance gov-token delegator))
  )
    (match (map-get? delegations delegator)
      old-delegate
      (begin
        (map-set delegated-power old-delegate
          (let ((current (default-to u0 (map-get? delegated-power old-delegate))))
            (if (>= current own-balance) (- current own-balance) u0)
          )
        )
        (map-delete delegations delegator)
        (ok true)
      )
      ERR-INVALID-PARAMETER
    )
  )
)

;; ------------------------------------------------------------
;; TREASURY
;; ------------------------------------------------------------

;; Deposit STX into the DAO treasury
(define-public (deposit-treasury (amount uint))
  (begin
    (asserts! (> amount u0) ERR-INVALID-PARAMETER)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set treasury-balance (+ (var-get treasury-balance) amount))
    (ok true)
  )
)

;; ------------------------------------------------------------
;; PROPOSALS
;; ------------------------------------------------------------

;; Create a general governance proposal
(define-public (create-proposal
    (title       (string-ascii 100))
    (description (string-utf8 500)))
  (let (
    (proposal-id  (+ (var-get proposal-count) u1))
    (bond         (var-get proposal-bond))
    (voting-start (+ stacks-block-height u1))
    (voting-end   (+ stacks-block-height (+ u1 (var-get voting-period))))
  )
    (asserts! (> (ft-get-balance gov-token tx-sender) u0) ERR-INSUFFICIENT-BALANCE)
    (if (> bond u0)
      (try! (stx-transfer? bond tx-sender (as-contract tx-sender)))
      true
    )
    (map-set proposals proposal-id {
      id:                 proposal-id,
      proposer:           tx-sender,
      title:              title,
      description:        description,
      proposal-type:      TYPE-GENERAL,
      stage:              STAGE-ACTIVE,
      created-at:         stacks-block-height,
      voting-start:       voting-start,
      voting-end:         voting-end,
      queue-start:        u0,
      executed-at:        u0,
      votes-for:          u0,
      votes-against:      u0,
      votes-abstain:      u0,
      treasury-recipient: none,
      treasury-amount:    none,
      param-key:          none,
      param-value:        none,
      bond-amount:        bond
    })
    (var-set proposal-count proposal-id)
    (ok proposal-id)
  )
)

;; Create a treasury spending proposal
(define-public (create-treasury-proposal
    (title       (string-ascii 100))
    (description (string-utf8 500))
    (recipient   principal)
    (amount      uint))
  (let (
    (proposal-id  (+ (var-get proposal-count) u1))
    (bond         (var-get proposal-bond))
    (voting-start (+ stacks-block-height u1))
    (voting-end   (+ stacks-block-height (+ u1 (var-get voting-period))))
    (max-spend    (/ (* (var-get treasury-balance) (var-get max-treasury-spend-pct)) u100))
  )
    (asserts! (> (ft-get-balance gov-token tx-sender) u0) ERR-INSUFFICIENT-BALANCE)
    (asserts! (> amount u0) ERR-INVALID-PARAMETER)
    (asserts! (<= amount (var-get treasury-balance)) ERR-TREASURY-INSUFFICIENT)
    (asserts! (<= amount max-spend) ERR-INVALID-PARAMETER)
    (if (> bond u0)
      (try! (stx-transfer? bond tx-sender (as-contract tx-sender)))
      true
    )
    (map-set proposals proposal-id {
      id:                 proposal-id,
      proposer:           tx-sender,
      title:              title,
      description:        description,
      proposal-type:      TYPE-TREASURY,
      stage:              STAGE-ACTIVE,
      created-at:         stacks-block-height,
      voting-start:       voting-start,
      voting-end:         voting-end,
      queue-start:        u0,
      executed-at:        u0,
      votes-for:          u0,
      votes-against:      u0,
      votes-abstain:      u0,
      treasury-recipient: (some recipient),
      treasury-amount:    (some amount),
      param-key:          none,
      param-value:        none,
      bond-amount:        bond
    })
    (var-set proposal-count proposal-id)
    (ok proposal-id)
  )
)

;; Create a governance parameter upgrade proposal
(define-public (create-param-proposal
    (title       (string-ascii 100))
    (description (string-utf8 500))
    (param-key   (string-ascii 50))
    (param-value uint))
  (let (
    (proposal-id  (+ (var-get proposal-count) u1))
    (bond         (var-get proposal-bond))
    (voting-start (+ stacks-block-height u1))
    (voting-end   (+ stacks-block-height (+ u1 (var-get voting-period))))
  )
    (asserts! (> (ft-get-balance gov-token tx-sender) u0) ERR-INSUFFICIENT-BALANCE)
    (if (> bond u0)
      (try! (stx-transfer? bond tx-sender (as-contract tx-sender)))
      true
    )
    (map-set proposals proposal-id {
      id:                 proposal-id,
      proposer:           tx-sender,
      title:              title,
      description:        description,
      proposal-type:      TYPE-PARAM,
      stage:              STAGE-ACTIVE,
      created-at:         stacks-block-height,
      voting-start:       voting-start,
      voting-end:         voting-end,
      queue-start:        u0,
      executed-at:        u0,
      votes-for:          u0,
      votes-against:      u0,
      votes-abstain:      u0,
      treasury-recipient: none,
      treasury-amount:    none,
      param-key:          (some param-key),
      param-value:        (some param-value),
      bond-amount:        bond
    })
    (var-set proposal-count proposal-id)
    (ok proposal-id)
  )
)

;; Cancel a proposal (proposer-only, while in ACTIVE stage)
(define-public (cancel-proposal (proposal-id uint))
  (let (
    (prop (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get proposer prop)) ERR-NOT-AUTHORIZED)
    (asserts! (or (is-eq (get stage prop) STAGE-DRAFT)
                  (is-eq (get stage prop) STAGE-ACTIVE)) ERR-PROPOSAL-NOT-ACTIVE)
    ;; Refund bond on cancellation
    (let ((bond (get bond-amount prop)))
      (if (> bond u0)
        (try! (as-contract (stx-transfer? bond tx-sender (get proposer prop))))
        true
      )
    )
    (map-set proposals proposal-id (merge prop { stage: STAGE-CANCELLED }))
    (ok true)
  )
)

;; ------------------------------------------------------------
;; VOTING
;; ------------------------------------------------------------

;; Cast a vote on an active proposal
(define-public (cast-vote (proposal-id uint) (vote-option uint))
  (let (
    (prop        (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
    (voter-power (get-voting-power tx-sender))
  )
    (asserts! (is-voting-active proposal-id) ERR-PROPOSAL-NOT-ACTIVE)
    (asserts! (is-none (map-get? votes { proposal-id: proposal-id, voter: tx-sender })) ERR-ALREADY-VOTED)
    (asserts! (> voter-power u0) ERR-INSUFFICIENT-BALANCE)
    (asserts! (or (is-eq vote-option VOTE-FOR)
                  (is-eq vote-option VOTE-AGAINST)
                  (is-eq vote-option VOTE-ABSTAIN)) ERR-INVALID-PARAMETER)
    ;; Record the vote
    (map-set votes
      { proposal-id: proposal-id, voter: tx-sender }
      { option: vote-option, voting-power: voter-power, block-height: stacks-block-height }
    )
    ;; Update tally
    (map-set proposals proposal-id
      (if (is-eq vote-option VOTE-FOR)
        (merge prop { votes-for:     (+ (get votes-for prop) voter-power) })
        (if (is-eq vote-option VOTE-AGAINST)
          (merge prop { votes-against: (+ (get votes-against prop) voter-power) })
          (merge prop { votes-abstain: (+ (get votes-abstain prop) voter-power) })
        )
      )
    )
    (ok voter-power)
  )
)

;; ------------------------------------------------------------
;; PROPOSAL LIFECYCLE
;; ------------------------------------------------------------

;; Finalize voting: move passing proposals to QUEUED, failing ones to DEFEATED
(define-public (finalize-voting (proposal-id uint))
  (let (
    (prop (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
  )
    (asserts! (is-eq (get stage prop) STAGE-ACTIVE) ERR-PROPOSAL-NOT-ACTIVE)
    (asserts! (> stacks-block-height (get voting-end prop)) ERR-PROPOSAL-NOT-ACTIVE)
    (if (proposal-passes proposal-id)
      (begin
        (map-set proposals proposal-id
          (merge prop { stage: STAGE-QUEUED, queue-start: stacks-block-height })
        )
        (ok STAGE-QUEUED)
      )
      (begin
        ;; Refund bond on defeat
        (let ((bond (get bond-amount prop)))
          (if (> bond u0)
            (try! (as-contract (stx-transfer? bond tx-sender (get proposer prop))))
            true
          )
        )
        (map-set proposals proposal-id (merge prop { stage: STAGE-DEFEATED }))
        (ok STAGE-DEFEATED)
      )
    )
  )
)

;; Execute a queued proposal after the timelock has elapsed
(define-public (execute-proposal (proposal-id uint))
  (let (
    (prop     (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
    (timelock (var-get timelock-period))
  )
    (asserts! (is-eq (get stage prop) STAGE-QUEUED) ERR-PROPOSAL-NOT-QUEUED)
    (asserts! (>= stacks-block-height (+ (get queue-start prop) timelock)) ERR-TIMELOCK-NOT-ELAPSED)
    ;; Dispatch execution by proposal type
    (try!
      (if (is-eq (get proposal-type prop) TYPE-TREASURY)
        (let (
          (recipient (unwrap! (get treasury-recipient prop) ERR-INVALID-PARAMETER))
          (amount    (unwrap! (get treasury-amount    prop) ERR-INVALID-PARAMETER))
        )
          (asserts! (<= amount (var-get treasury-balance)) ERR-TREASURY-INSUFFICIENT)
          (try! (as-contract (stx-transfer? amount tx-sender recipient)))
          (var-set treasury-balance (- (var-get treasury-balance) amount))
          (map-set treasury-disbursements proposal-id {
            recipient:   recipient,
            amount:      amount,
            executed-at: stacks-block-height
          })
          (ok true)
        )
        (if (is-eq (get proposal-type prop) TYPE-PARAM)
          (let (
            (p-key (unwrap! (get param-key   prop) ERR-INVALID-PARAMETER))
            (p-val (unwrap! (get param-value prop) ERR-INVALID-PARAMETER))
          )
            (apply-param-change p-key p-val)
          )
          ;; TYPE-GENERAL and TYPE-UPGRADE: record execution only
          (ok true)
        )
      )
    )
    ;; Refund bond on successful execution
    (let ((bond (get bond-amount prop)))
      (if (> bond u0)
        (try! (as-contract (stx-transfer? bond tx-sender (get proposer prop))))
        true
      )
    )
    (map-set proposals proposal-id
      (merge prop { stage: STAGE-EXECUTED, executed-at: stacks-block-height })
    )
    (ok true)
  )
)

;; Guardian veto: cancel a queued proposal before execution
(define-public (veto-proposal (proposal-id uint))
  (let (
    (prop (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (var-get guardian)) ERR-GUARDIAN-ONLY)
    (asserts! (is-eq (get stage prop) STAGE-QUEUED) ERR-PROPOSAL-NOT-QUEUED)
    (map-set proposals proposal-id (merge prop { stage: STAGE-VETOED }))
    (ok true)
  )
)

;; read only functions

;; Get full proposal details
(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

;; Get vote cast by a specific voter on a proposal
(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? votes { proposal-id: proposal-id, voter: voter })
)

;; Get effective voting power of an address
(define-read-only (get-voting-power-of (who principal))
  (get-voting-power who)
)

;; Get raw governance token balance
(define-read-only (get-token-balance (who principal))
  (ft-get-balance gov-token who)
)

;; Get total token supply
(define-read-only (get-total-supply)
  (ft-get-supply gov-token)
)

;; Get current treasury STX balance
(define-read-only (get-treasury-balance)
  (var-get treasury-balance)
)

;; Get all current governance parameters
(define-read-only (get-governance-params)
  {
    voting-period:          (var-get voting-period),
    timelock-period:        (var-get timelock-period),
    quorum-threshold:       (var-get quorum-threshold),
    approval-threshold:     (var-get approval-threshold),
    proposal-bond:          (var-get proposal-bond),
    max-treasury-spend-pct: (var-get max-treasury-spend-pct)
  }
)

;; Get total number of proposals created
(define-read-only (get-proposal-count)
  (var-get proposal-count)
)

;; Get total DAO member count
(define-read-only (get-member-count)
  (var-get member-count)
)

;; Get member info for a principal
(define-read-only (get-member (who principal))
  (map-get? members who)
)

;; Get current guardian principal
(define-read-only (get-guardian)
  (var-get guardian)
)

;; Get delegation target for a delegator
(define-read-only (get-delegation (delegator principal))
  (map-get? delegations delegator)
)

;; Get total delegated power accumulated by a delegate
(define-read-only (get-delegated-power (who principal))
  (default-to u0 (map-get? delegated-power who))
)

;; Check whether a proposal's voting window is currently open
(define-read-only (is-proposal-active (proposal-id uint))
  (is-voting-active proposal-id)
)

;; Check whether a proposal currently meets passing criteria
(define-read-only (check-proposal-passes (proposal-id uint))
  (proposal-passes proposal-id)
)

;; Get treasury disbursement record for an executed treasury proposal
(define-read-only (get-disbursement (proposal-id uint))
  (map-get? treasury-disbursements proposal-id)
)

;; Get remaining voting blocks for an active proposal (0 if ended)
(define-read-only (get-voting-time-remaining (proposal-id uint))
  (match (map-get? proposals proposal-id)
    prop
    (if (and (is-eq (get stage prop) STAGE-ACTIVE)
             (> (get voting-end prop) stacks-block-height))
      (- (get voting-end prop) stacks-block-height)
      u0
    )
    u0
  )
)

;; Get remaining timelock blocks for a queued proposal (0 if ready to execute)
(define-read-only (get-timelock-remaining (proposal-id uint))
  (match (map-get? proposals proposal-id)
    prop
    (if (is-eq (get stage prop) STAGE-QUEUED)
      (let ((unlock-at (+ (get queue-start prop) (var-get timelock-period))))
        (if (> unlock-at stacks-block-height)
          (- unlock-at stacks-block-height)
          u0
        )
      )
      u0
    )
    u0
  )
)
