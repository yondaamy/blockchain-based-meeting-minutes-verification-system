;; title: meeting-record-contract
;; version: 1.0.0
;; summary: Smart contract to log official meeting details and timestamps
;; description: This contract manages meeting lifecycle, attendance tracking, minutes recording,
;;              and provides an immutable audit trail for corporate governance.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u300))
(define-constant err-not-found (err u301))
(define-constant err-unauthorized (err u302))
(define-constant err-invalid-status (err u303))
(define-constant err-meeting-closed (err u304))
(define-constant err-already-attended (err u305))
(define-constant err-not-participant (err u306))
(define-constant err-meeting-started (err u307))
(define-constant err-invalid-time (err u308))

;; Meeting status codes
(define-constant status-scheduled u0)
(define-constant status-in-progress u1)
(define-constant status-completed u2)
(define-constant status-cancelled u3)

;; Participant roles
(define-constant role-organizer u0)
(define-constant role-participant u1)
(define-constant role-observer u2)

;; Data Variables
(define-data-var meeting-counter uint u0)
(define-data-var minutes-counter uint u0)
(define-data-var action-item-counter uint u0)
(define-data-var contract-paused bool false)

;; Data Maps

;; Meeting details
(define-map meetings
  { meeting-id: uint }
  {
    organizer: principal,
    title: (string-ascii 256),
    description: (string-ascii 512),
    location: (string-ascii 128),
    scheduled-time: uint,
    start-time: uint,
    end-time: uint,
    status: uint,
    quorum-required: uint,
    total-participants: uint,
    attendees-count: uint,
    created-at: uint,
    document-hash: (string-ascii 64)
  }
)

;; Meeting participants
(define-map meeting-participants
  { meeting-id: uint, participant: principal }
  {
    role: uint,
    invited: bool,
    attended: bool,
    attendance-time: uint,
    notes: (string-ascii 256)
  }
)

;; Meeting minutes entries
(define-map meeting-minutes
  { minutes-id: uint }
  {
    meeting-id: uint,
    recorded-by: principal,
    content: (string-ascii 1024),
    content-hash: (string-ascii 64),
    recorded-at: uint,
    minutes-type: uint  ;; 0=discussion, 1=decision, 2=note
  }
)

;; Action items from meetings
(define-map action-items
  { action-id: uint }
  {
    meeting-id: uint,
    assigned-to: principal,
    description: (string-ascii 512),
    due-date: uint,
    status: uint,  ;; 0=pending, 1=in-progress, 2=completed
    created-at: uint,
    completed-at: uint
  }
)

;; Organization settings
(define-map organizations
  { org-id: uint }
  {
    name: (string-ascii 128),
    admin: principal,
    created-at: uint,
    active: bool
  }
)

;; Meeting agenda items
(define-map agenda-items
  { meeting-id: uint, item-index: uint }
  {
    title: (string-ascii 256),
    description: (string-ascii 512),
    duration-minutes: uint,
    presenter: (optional principal)
  }
)

;; Organization counter
(define-data-var org-counter uint u0)

;; Public Functions

;; Create organization
(define-public (create-organization (name (string-ascii 128)))
  (let
    (
      (org-id (+ (var-get org-counter) u1))
      (current-block stacks-block-height)
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (map-set organizations
      { org-id: org-id }
      {
        name: name,
        admin: tx-sender,
        created-at: current-block,
        active: true
      }
    )
    (var-set org-counter org-id)
    (ok org-id)
  )
)

;; Create a new meeting
(define-public (create-meeting
    (title (string-ascii 256))
    (description (string-ascii 512))
    (location (string-ascii 128))
    (scheduled-time uint)
    (quorum-required uint)
  )
  (let
    (
      (meeting-id (+ (var-get meeting-counter) u1))
      (current-block stacks-block-height)
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (> scheduled-time current-block) err-invalid-time)
    (map-set meetings
      { meeting-id: meeting-id }
      {
        organizer: tx-sender,
        title: title,
        description: description,
        location: location,
        scheduled-time: scheduled-time,
        start-time: u0,
        end-time: u0,
        status: status-scheduled,
        quorum-required: quorum-required,
        total-participants: u0,
        attendees-count: u0,
        created-at: current-block,
        document-hash: ""
      }
    )
    (var-set meeting-counter meeting-id)
    (ok meeting-id)
  )
)

;; Add participant to meeting
(define-public (add-participant
    (meeting-id uint)
    (participant principal)
    (role uint)
  )
  (let
    (
      (meeting (unwrap! (map-get? meetings { meeting-id: meeting-id }) err-not-found))
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (is-eq tx-sender (get organizer meeting)) err-unauthorized)
    (asserts! (is-eq (get status meeting) status-scheduled) err-meeting-started)
    (map-set meeting-participants
      { meeting-id: meeting-id, participant: participant }
      {
        role: role,
        invited: true,
        attended: false,
        attendance-time: u0,
        notes: ""
      }
    )
    (map-set meetings
      { meeting-id: meeting-id }
      (merge meeting { total-participants: (+ (get total-participants meeting) u1) })
    )
    (ok true)
  )
)

;; Add agenda item
(define-public (add-agenda-item
    (meeting-id uint)
    (item-index uint)
    (title (string-ascii 256))
    (description (string-ascii 512))
    (duration-minutes uint)
    (presenter (optional principal))
  )
  (let
    (
      (meeting (unwrap! (map-get? meetings { meeting-id: meeting-id }) err-not-found))
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (is-eq tx-sender (get organizer meeting)) err-unauthorized)
    (asserts! (is-eq (get status meeting) status-scheduled) err-meeting-started)
    (map-set agenda-items
      { meeting-id: meeting-id, item-index: item-index }
      {
        title: title,
        description: description,
        duration-minutes: duration-minutes,
        presenter: presenter
      }
    )
    (ok true)
  )
)

;; Start meeting
(define-public (start-meeting (meeting-id uint))
  (let
    (
      (meeting (unwrap! (map-get? meetings { meeting-id: meeting-id }) err-not-found))
      (current-block stacks-block-height)
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (is-eq tx-sender (get organizer meeting)) err-unauthorized)
    (asserts! (is-eq (get status meeting) status-scheduled) err-invalid-status)
    (map-set meetings
      { meeting-id: meeting-id }
      (merge meeting {
        status: status-in-progress,
        start-time: current-block
      })
    )
    (ok true)
  )
)

;; Mark attendance
(define-public (mark-attendance (meeting-id uint))
  (let
    (
      (meeting (unwrap! (map-get? meetings { meeting-id: meeting-id }) err-not-found))
      (participant-info (unwrap! (map-get? meeting-participants { meeting-id: meeting-id, participant: tx-sender }) err-not-participant))
      (current-block stacks-block-height)
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (is-eq (get status meeting) status-in-progress) err-invalid-status)
    (asserts! (get invited participant-info) err-not-participant)
    (asserts! (not (get attended participant-info)) err-already-attended)
    (map-set meeting-participants
      { meeting-id: meeting-id, participant: tx-sender }
      (merge participant-info {
        attended: true,
        attendance-time: current-block
      })
    )
    (map-set meetings
      { meeting-id: meeting-id }
      (merge meeting { attendees-count: (+ (get attendees-count meeting) u1) })
    )
    (ok true)
  )
)

;; Record meeting minutes
(define-public (record-minutes
    (meeting-id uint)
    (content (string-ascii 1024))
    (content-hash (string-ascii 64))
    (minutes-type uint)
  )
  (let
    (
      (meeting (unwrap! (map-get? meetings { meeting-id: meeting-id }) err-not-found))
      (participant-info (map-get? meeting-participants { meeting-id: meeting-id, participant: tx-sender }))
      (minutes-id (+ (var-get minutes-counter) u1))
      (current-block stacks-block-height)
      (is-organizer (is-eq tx-sender (get organizer meeting)))
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (is-eq (get status meeting) status-in-progress) err-invalid-status)
    (asserts! (or is-organizer (is-some participant-info)) err-unauthorized)
    (map-set meeting-minutes
      { minutes-id: minutes-id }
      {
        meeting-id: meeting-id,
        recorded-by: tx-sender,
        content: content,
        content-hash: content-hash,
        recorded-at: current-block,
        minutes-type: minutes-type
      }
    )
    (var-set minutes-counter minutes-id)
    (ok minutes-id)
  )
)

;; Create action item
(define-public (create-action-item
    (meeting-id uint)
    (assigned-to principal)
    (description (string-ascii 512))
    (due-date uint)
  )
  (let
    (
      (meeting (unwrap! (map-get? meetings { meeting-id: meeting-id }) err-not-found))
      (action-id (+ (var-get action-item-counter) u1))
      (current-block stacks-block-height)
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (is-eq tx-sender (get organizer meeting)) err-unauthorized)
    (map-set action-items
      { action-id: action-id }
      {
        meeting-id: meeting-id,
        assigned-to: assigned-to,
        description: description,
        due-date: due-date,
        status: u0,
        created-at: current-block,
        completed-at: u0
      }
    )
    (var-set action-item-counter action-id)
    (ok action-id)
  )
)

;; Update action item status
(define-public (update-action-item-status (action-id uint) (new-status uint))
  (let
    (
      (action (unwrap! (map-get? action-items { action-id: action-id }) err-not-found))
      (current-block stacks-block-height)
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (is-eq tx-sender (get assigned-to action)) err-unauthorized)
    (map-set action-items
      { action-id: action-id }
      (merge action {
        status: new-status,
        completed-at: (if (is-eq new-status u2) current-block u0)
      })
    )
    (ok true)
  )
)

;; End meeting
(define-public (end-meeting (meeting-id uint) (document-hash (string-ascii 64)))
  (let
    (
      (meeting (unwrap! (map-get? meetings { meeting-id: meeting-id }) err-not-found))
      (current-block stacks-block-height)
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (is-eq tx-sender (get organizer meeting)) err-unauthorized)
    (asserts! (is-eq (get status meeting) status-in-progress) err-invalid-status)
    (map-set meetings
      { meeting-id: meeting-id }
      (merge meeting {
        status: status-completed,
        end-time: current-block,
        document-hash: document-hash
      })
    )
    (ok true)
  )
)

;; Cancel meeting
(define-public (cancel-meeting (meeting-id uint))
  (let
    (
      (meeting (unwrap! (map-get? meetings { meeting-id: meeting-id }) err-not-found))
    )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (is-eq tx-sender (get organizer meeting)) err-unauthorized)
    (asserts! (is-eq (get status meeting) status-scheduled) err-invalid-status)
    (map-set meetings
      { meeting-id: meeting-id }
      (merge meeting { status: status-cancelled })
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

;; Get meeting details
(define-read-only (get-meeting (meeting-id uint))
  (map-get? meetings { meeting-id: meeting-id })
)

;; Get participant info
(define-read-only (get-participant-info (meeting-id uint) (participant principal))
  (map-get? meeting-participants { meeting-id: meeting-id, participant: participant })
)

;; Get meeting minutes
(define-read-only (get-minutes (minutes-id uint))
  (map-get? meeting-minutes { minutes-id: minutes-id })
)

;; Get action item
(define-read-only (get-action-item (action-id uint))
  (map-get? action-items { action-id: action-id })
)

;; Get agenda item
(define-read-only (get-agenda-item (meeting-id uint) (item-index uint))
  (map-get? agenda-items { meeting-id: meeting-id, item-index: item-index })
)

;; Get organization
(define-read-only (get-organization (org-id uint))
  (map-get? organizations { org-id: org-id })
)

;; Check if quorum met
(define-read-only (is-quorum-met (meeting-id uint))
  (match (map-get? meetings { meeting-id: meeting-id })
    meeting (>= (get attendees-count meeting) (get quorum-required meeting))
    false
  )
)

;; Get meeting count
(define-read-only (get-meeting-count)
  (var-get meeting-counter)
)

;; Get minutes count
(define-read-only (get-minutes-count)
  (var-get minutes-counter)
)

;; Get action items count
(define-read-only (get-action-items-count)
  (var-get action-item-counter)
)

;; Check if contract is paused
(define-read-only (is-paused)
  (var-get contract-paused)
)

;; Get contract owner
(define-read-only (get-contract-owner)
  contract-owner
)

