;; Community Garden Maintenance Tracking Contract
;; Track community service hours for garden upkeep

;; Constants
(define-constant ERR_UNAUTHORIZED (err u300))
(define-constant ERR_TASK_NOT_FOUND (err u301))
(define-constant ERR_INVALID_TASK (err u302))
(define-constant ERR_TASK_COMPLETED (err u303))
(define-constant ERR_INVALID_HOURS (err u304))
(define-constant ERR_ALREADY_ASSIGNED (err u305))
(define-constant ERR_NOT_ASSIGNED (err u306))
(define-constant MIN_TASK_HOURS u1)
(define-constant MAX_TASK_HOURS u24)
(define-constant TASK_EXPIRY_BLOCKS u1440) ;; Approximately 1 day

;; Data Variables
(define-data-var task-counter uint u0)
(define-data-var current-season uint u1)
(define-data-var admin principal tx-sender)
(define-data-var total-maintenance-hours uint u0)

;; Data Maps
(define-map maintenance-tasks
  { task-id: uint }
  {
    title: (string-ascii 100),
    description: (string-ascii 500),
    category: (string-ascii 50),
    estimated-hours: uint,
    priority-level: uint,
    created-by: principal,
    created-at: uint,
    assigned-to: (optional principal),
    assigned-at: uint,
    completed: bool,
    completed-at: uint,
    actual-hours: uint,
    verified: bool,
    season: uint
  }
)

(define-map member-maintenance-records
  { member: principal, season: uint }
  {
    total-hours: uint,
    tasks-completed: uint,
    tasks-assigned: uint,
    average-rating: uint,
    last-activity: uint,
    contribution-score: uint
  }
)

(define-map task-assignments
  { task-id: uint, member: principal }
  {
    assigned-date: uint,
    estimated-completion: uint,
    status: (string-ascii 20),
    progress-notes: (string-ascii 200)
  }
)

(define-map maintenance-categories
  { category: (string-ascii 50) }
  {
    total-tasks: uint,
    completed-tasks: uint,
    total-hours: uint,
    avg-hours-per-task: uint,
    priority-weight: uint
  }
)

(define-map seasonal-maintenance-stats
  { season: uint }
  {
    total-tasks-created: uint,
    total-tasks-completed: uint,
    total-hours-logged: uint,
    active-volunteers: uint,
    completion-rate: uint
  }
)

(define-map task-verifications
  { task-id: uint }
  {
    verified-by: principal,
    verification-date: uint,
    quality-rating: uint,
    verification-notes: (string-ascii 200),
    approved: bool
  }
)

(define-map volunteer-preferences
  { member: principal }
  {
    preferred-categories: (list 5 (string-ascii 50)),
    max-hours-per-task: uint,
    availability-days: (list 7 (string-ascii 10)),
    notification-enabled: bool,
    updated: uint
  }
)

;; Private Functions
(define-private (is-admin (user principal))
  (is-eq user (var-get admin))
)

(define-private (calculate-contribution-score (total-hours uint) (tasks-completed uint) (average-rating uint))
  (let (
    (hours-score (* total-hours u2))
    (completion-bonus (* tasks-completed u5))
    (quality-bonus (if (>= average-rating u8) u15 u0))
  )
  (+ hours-score completion-bonus quality-bonus)
  )
)

(define-private (update-category-stats (category (string-ascii 50)) (hours uint) (completed bool))
  (let (
    (current-stats (default-to
      { total-tasks: u0, completed-tasks: u0, total-hours: u0, avg-hours-per-task: u0, priority-weight: u5 }
      (map-get? maintenance-categories { category: category })
    ))
    (new-total-tasks (+ (get total-tasks current-stats) u1))
    (new-completed (if completed (+ (get completed-tasks current-stats) u1) (get completed-tasks current-stats)))
    (new-total-hours (+ (get total-hours current-stats) hours))
    (new-avg-hours (if (> new-total-tasks u0) (/ new-total-hours new-total-tasks) u0))
  )
  (map-set maintenance-categories
    { category: category }
    {
      total-tasks: new-total-tasks,
      completed-tasks: new-completed,
      total-hours: new-total-hours,
      avg-hours-per-task: new-avg-hours,
      priority-weight: (get priority-weight current-stats)
    }
  )
  )
)

(define-private (update-seasonal-stats (season uint) (task-created bool) (task-completed bool) (hours uint))
  (let (
    (current-stats (default-to
      { total-tasks-created: u0, total-tasks-completed: u0, total-hours-logged: u0, active-volunteers: u0, completion-rate: u0 }
      (map-get? seasonal-maintenance-stats { season: season })
    ))
    (new-created (if task-created (+ (get total-tasks-created current-stats) u1) (get total-tasks-created current-stats)))
    (new-completed (if task-completed (+ (get total-tasks-completed current-stats) u1) (get total-tasks-completed current-stats)))
    (new-hours (+ (get total-hours-logged current-stats) hours))
    (new-completion-rate (if (> new-created u0) (/ (* new-completed u100) new-created) u0))
  )
  (map-set seasonal-maintenance-stats
    { season: season }
    {
      total-tasks-created: new-created,
      total-tasks-completed: new-completed,
      total-hours-logged: new-hours,
      active-volunteers: (get active-volunteers current-stats),
      completion-rate: new-completion-rate
    }
  )
  )
)

;; Public Functions - Admin Only
(define-public (start-maintenance-season)
  (begin
    (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
    (var-set current-season (+ (var-get current-season) u1))
    (var-set total-maintenance-hours u0)
    (ok (var-get current-season))
  )
)

(define-public (verify-task-completion (task-id uint) (quality-rating uint) (notes (string-ascii 200)))
  (begin
    (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
    (asserts! (and (>= quality-rating u1) (<= quality-rating u10)) ERR_INVALID_TASK)
    
    (let (
      (task (unwrap! (map-get? maintenance-tasks { task-id: task-id }) ERR_TASK_NOT_FOUND))
    )
      (asserts! (get completed task) ERR_INVALID_TASK)
      (asserts! (not (get verified task)) ERR_TASK_COMPLETED)
      
      ;; Mark task as verified
      (map-set maintenance-tasks
        { task-id: task-id }
        (merge task { verified: true })
      )
      
      ;; Record verification details
      (map-set task-verifications
        { task-id: task-id }
        {
          verified-by: tx-sender,
          verification-date: burn-block-height,
          quality-rating: quality-rating,
          verification-notes: notes,
          approved: (>= quality-rating u6)
        }
      )
      
      ;; Update member's record if task is assigned
      (if (is-some (get assigned-to task))
        (let (
          (assignee (unwrap-panic (get assigned-to task)))
          (current-record (default-to
            { total-hours: u0, tasks-completed: u0, tasks-assigned: u0, average-rating: u0, last-activity: u0, contribution-score: u0 }
            (map-get? member-maintenance-records { member: assignee, season: (get season task) })
          ))
          (new-tasks-completed (+ (get tasks-completed current-record) u1))
          (new-avg-rating (/ (+ (* (get average-rating current-record) (get tasks-completed current-record)) quality-rating) new-tasks-completed))
          (new-contribution-score (calculate-contribution-score 
            (get total-hours current-record) 
            new-tasks-completed 
            new-avg-rating
          ))
        )
          (map-set member-maintenance-records
            { member: assignee, season: (get season task) }
            (merge current-record {
              tasks-completed: new-tasks-completed,
              average-rating: new-avg-rating,
              contribution-score: new-contribution-score,
              last-activity: burn-block-height
            })
          )
        )
        true
      )
      
      (ok true)
    )
  )
)

;; Public Functions - Member Functions
(define-public (create-maintenance-task (title (string-ascii 100)) (description (string-ascii 500)) (category (string-ascii 50)) (estimated-hours uint) (priority-level uint))
  (begin
    (asserts! (and (>= estimated-hours MIN_TASK_HOURS) (<= estimated-hours MAX_TASK_HOURS)) ERR_INVALID_HOURS)
    (asserts! (and (>= priority-level u1) (<= priority-level u5)) ERR_INVALID_TASK)
    
    (let (
      (task-id (+ (var-get task-counter) u1))
      (season (var-get current-season))
    )
      ;; Create task
      (map-set maintenance-tasks
        { task-id: task-id }
        {
          title: title,
          description: description,
          category: category,
          estimated-hours: estimated-hours,
          priority-level: priority-level,
          created-by: tx-sender,
          created-at: burn-block-height,
          assigned-to: none,
          assigned-at: u0,
          completed: false,
          completed-at: u0,
          actual-hours: u0,
          verified: false,
          season: season
        }
      )
      
      ;; Update category stats
      (update-category-stats category estimated-hours false)
      
      ;; Update seasonal stats
      (update-seasonal-stats season true false u0)
      
      (var-set task-counter task-id)
      (ok task-id)
    )
  )
)

(define-public (assign-task (task-id uint))
  (begin
    (let (
      (task (unwrap! (map-get? maintenance-tasks { task-id: task-id }) ERR_TASK_NOT_FOUND))
    )
      (asserts! (is-none (get assigned-to task)) ERR_ALREADY_ASSIGNED)
      (asserts! (not (get completed task)) ERR_TASK_COMPLETED)
      
      ;; Assign task to sender
      (map-set maintenance-tasks
        { task-id: task-id }
        (merge task {
          assigned-to: (some tx-sender),
          assigned-at: burn-block-height
        })
      )
      
      ;; Create assignment record
      (map-set task-assignments
        { task-id: task-id, member: tx-sender }
        {
          assigned-date: burn-block-height,
          estimated-completion: (+ burn-block-height TASK_EXPIRY_BLOCKS),
          status: "assigned",
          progress-notes: ""
        }
      )
      
      ;; Update member record
      (let (
        (current-record (default-to
          { total-hours: u0, tasks-completed: u0, tasks-assigned: u0, average-rating: u0, last-activity: u0, contribution-score: u0 }
          (map-get? member-maintenance-records { member: tx-sender, season: (get season task) })
        ))
      )
        (map-set member-maintenance-records
          { member: tx-sender, season: (get season task) }
          (merge current-record {
            tasks-assigned: (+ (get tasks-assigned current-record) u1),
            last-activity: burn-block-height
          })
        )
      )
      
      (ok true)
    )
  )
)

(define-public (complete-task (task-id uint) (actual-hours uint) (notes (string-ascii 200)))
  (begin
    (asserts! (and (>= actual-hours MIN_TASK_HOURS) (<= actual-hours MAX_TASK_HOURS)) ERR_INVALID_HOURS)
    
    (let (
      (task (unwrap! (map-get? maintenance-tasks { task-id: task-id }) ERR_TASK_NOT_FOUND))
    )
      (asserts! (is-eq (some tx-sender) (get assigned-to task)) ERR_NOT_ASSIGNED)
      (asserts! (not (get completed task)) ERR_TASK_COMPLETED)
      
      ;; Mark task as completed
      (map-set maintenance-tasks
        { task-id: task-id }
        (merge task {
          completed: true,
          completed-at: burn-block-height,
          actual-hours: actual-hours
        })
      )
      
      ;; Update assignment status
      (let (
        (assignment (unwrap-panic (map-get? task-assignments { task-id: task-id, member: tx-sender })))
      )
        (map-set task-assignments
          { task-id: task-id, member: tx-sender }
          (merge assignment {
            status: "completed",
            progress-notes: notes
          })
        )
      )
      
      ;; Update member maintenance record
      (let (
        (current-record (default-to
          { total-hours: u0, tasks-completed: u0, tasks-assigned: u0, average-rating: u0, last-activity: u0, contribution-score: u0 }
          (map-get? member-maintenance-records { member: tx-sender, season: (get season task) })
        ))
        (new-total-hours (+ (get total-hours current-record) actual-hours))
      )
        (map-set member-maintenance-records
          { member: tx-sender, season: (get season task) }
          (merge current-record {
            total-hours: new-total-hours,
            last-activity: burn-block-height
          })
        )
      )
      
      ;; Update category and seasonal stats
      (update-category-stats (get category task) actual-hours true)
      (update-seasonal-stats (get season task) false true actual-hours)
      
      (var-set total-maintenance-hours (+ (var-get total-maintenance-hours) actual-hours))
      (ok true)
    )
  )
)

(define-public (update-task-progress (task-id uint) (status (string-ascii 20)) (notes (string-ascii 200)))
  (begin
    (let (
      (task (unwrap! (map-get? maintenance-tasks { task-id: task-id }) ERR_TASK_NOT_FOUND))
      (assignment (unwrap! (map-get? task-assignments { task-id: task-id, member: tx-sender }) ERR_NOT_ASSIGNED))
    )
      (asserts! (is-eq (some tx-sender) (get assigned-to task)) ERR_NOT_ASSIGNED)
      (asserts! (not (get completed task)) ERR_TASK_COMPLETED)
      
      (map-set task-assignments
        { task-id: task-id, member: tx-sender }
        (merge assignment {
          status: status,
          progress-notes: notes
        })
      )
      
      (ok true)
    )
  )
)

(define-public (set-volunteer-preferences (preferred-categories (list 5 (string-ascii 50))) (max-hours uint) (availability (list 7 (string-ascii 10))) (notifications bool))
  (begin
    (asserts! (and (>= max-hours u1) (<= max-hours u12)) ERR_INVALID_HOURS)
    
    (map-set volunteer-preferences
      { member: tx-sender }
      {
        preferred-categories: preferred-categories,
        max-hours-per-task: max-hours,
        availability-days: availability,
        notification-enabled: notifications,
        updated: burn-block-height
      }
    )
    (ok true)
  )
)

;; Read-Only Functions
(define-read-only (get-task-info (task-id uint))
  (map-get? maintenance-tasks { task-id: task-id })
)

(define-read-only (get-member-maintenance-record (member principal) (season uint))
  (map-get? member-maintenance-records { member: member, season: season })
)

(define-read-only (get-task-assignment (task-id uint) (member principal))
  (map-get? task-assignments { task-id: task-id, member: member })
)

(define-read-only (get-category-stats (category (string-ascii 50)))
  (map-get? maintenance-categories { category: category })
)

(define-read-only (get-seasonal-stats (season uint))
  (map-get? seasonal-maintenance-stats { season: season })
)

(define-read-only (get-task-verification (task-id uint))
  (map-get? task-verifications { task-id: task-id })
)

(define-read-only (get-volunteer-preferences (member principal))
  (map-get? volunteer-preferences { member: member })
)

(define-read-only (get-current-season)
  (var-get current-season)
)

(define-read-only (get-total-maintenance-hours)
  (var-get total-maintenance-hours)
)

(define-read-only (get-task-counter)
  (var-get task-counter)
)

(define-read-only (calculate-member-contribution-score (total-hours uint) (tasks-completed uint) (avg-rating uint))
  (calculate-contribution-score total-hours tasks-completed avg-rating)
)

(define-read-only (get-admin)
  (var-get admin)
)
