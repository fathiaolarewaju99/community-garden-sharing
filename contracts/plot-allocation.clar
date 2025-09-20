;; Community Garden Plot Allocation Contract
;; Fair allocation of garden plots based on participation and need

;; Constants
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_PLOT_NOT_AVAILABLE (err u101))
(define-constant ERR_ALREADY_ALLOCATED (err u102))
(define-constant ERR_INVALID_PLOT (err u103))
(define-constant ERR_INSUFFICIENT_PARTICIPATION (err u104))
(define-constant ERR_INVALID_SEASON (err u105))
(define-constant ERR_PLOT_NOT_FOUND (err u106))
(define-constant ADMIN tx-sender)
(define-constant MIN_PARTICIPATION_SCORE u10)
(define-constant MAX_PLOTS_PER_MEMBER u3)

;; Data Variables
(define-data-var current-season uint u1)
(define-data-var total-plots uint u100)
(define-data-var allocated-plots uint u0)
(define-data-var admin principal tx-sender)

;; Data Maps
(define-map plots
  { plot-id: uint }
  {
    allocated: bool,
    owner: (optional principal),
    size: uint,
    location: (string-ascii 100),
    season-allocated: uint,
    allocation-date: uint
  }
)

(define-map member-profiles
  { member: principal }
  {
    participation-score: uint,
    plots-owned: uint,
    total-seasons: uint,
    active: bool,
    join-date: uint,
    last-activity: uint
  }
)

(define-map allocation-requests
  { member: principal, season: uint }
  {
    requested-plots: uint,
    need-level: uint,
    request-date: uint,
    approved: bool,
    family-size: uint
  }
)

(define-map season-stats
  { season: uint }
  {
    total-requests: uint,
    approved-requests: uint,
    start-block: uint,
    end-block: uint,
    active: bool
  }
)

(define-map plot-maintenance
  { plot-id: uint, season: uint }
  {
    maintenance-score: uint,
    last-maintained: uint,
    issues-reported: uint,
    resolved-issues: uint
  }
)

;; Private Functions
(define-private (is-admin (user principal))
  (is-eq user (var-get admin))
)

(define-private (calculate-allocation-score (member principal) (need-level uint))
  (let (
    (profile (default-to 
      { participation-score: u0, plots-owned: u0, total-seasons: u0, active: false, join-date: u0, last-activity: u0 }
      (map-get? member-profiles { member: member })
    ))
    (participation-weight (* (get participation-score profile) u3))
    (need-weight (* need-level u2))
    (experience-bonus (if (>= (get total-seasons profile) u3) u15 u0))
  )
  (+ participation-weight need-weight experience-bonus)
  )
)

(define-private (update-member-activity (member principal))
  (let (
    (current-profile (default-to
      { participation-score: u0, plots-owned: u0, total-seasons: u0, active: true, join-date: u0, last-activity: u0 }
      (map-get? member-profiles { member: member })
    ))
  )
  (map-set member-profiles
    { member: member }
    (merge current-profile { last-activity: burn-block-height })
  )
  )
)

;; Public Functions - Admin Only
(define-public (initialize-plots (total uint))
  (begin
    (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
    (var-set total-plots total)
    (var-set allocated-plots u0)
    (ok true)
  )
)

(define-public (create-plot (plot-id uint) (size uint) (location (string-ascii 100)))
  (begin
    (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-none (map-get? plots { plot-id: plot-id })) ERR_ALREADY_ALLOCATED)
    (map-set plots
      { plot-id: plot-id }
      {
        allocated: false,
        owner: none,
        size: size,
        location: location,
        season-allocated: u0,
        allocation-date: u0
      }
    )
    (ok true)
  )
)

(define-public (start-new-season)
  (begin
    (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
    (let ((new-season (+ (var-get current-season) u1)))
      (var-set current-season new-season)
      (map-set season-stats
        { season: new-season }
        {
          total-requests: u0,
          approved-requests: u0,
          start-block: burn-block-height,
          end-block: (+ burn-block-height u10080), ;; Approximately 1 week
          active: true
        }
      )
      (var-set allocated-plots u0)
      (ok new-season)
    )
  )
)

(define-public (approve-allocation-request (member principal) (plot-id uint))
  (begin
    (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
    (let (
      (plot (unwrap! (map-get? plots { plot-id: plot-id }) ERR_PLOT_NOT_FOUND))
      (season (var-get current-season))
      (request (map-get? allocation-requests { member: member, season: season }))
    )
      (asserts! (not (get allocated plot)) ERR_PLOT_NOT_AVAILABLE)
      (asserts! (is-some request) ERR_INVALID_PLOT)
      
      ;; Allocate plot to member
      (map-set plots
        { plot-id: plot-id }
        (merge plot {
          allocated: true,
          owner: (some member),
          season-allocated: season,
          allocation-date: burn-block-height
        })
      )
      
      ;; Update member profile
      (let (
        (profile (default-to
          { participation-score: u0, plots-owned: u0, total-seasons: u0, active: true, join-date: burn-block-height, last-activity: burn-block-height }
          (map-get? member-profiles { member: member })
        ))
      )
        (map-set member-profiles
          { member: member }
          (merge profile {
            plots-owned: (+ (get plots-owned profile) u1),
            total-seasons: (+ (get total-seasons profile) u1),
            last-activity: burn-block-height
          })
        )
      )
      
      ;; Update allocation request
      (map-set allocation-requests
        { member: member, season: season }
        (merge (unwrap-panic request) { approved: true })
      )
      
      (var-set allocated-plots (+ (var-get allocated-plots) u1))
      (ok true)
    )
  )
)

;; Public Functions - Member Functions
(define-public (register-member)
  (begin
    (asserts! (is-none (map-get? member-profiles { member: tx-sender })) ERR_ALREADY_ALLOCATED)
    (map-set member-profiles
      { member: tx-sender }
      {
        participation-score: u5, ;; Starting score
        plots-owned: u0,
        total-seasons: u0,
        active: true,
        join-date: burn-block-height,
        last-activity: burn-block-height
      }
    )
    (ok true)
  )
)

(define-public (request-plot-allocation (requested-plots uint) (need-level uint) (family-size uint))
  (begin
    (asserts! (<= requested-plots MAX_PLOTS_PER_MEMBER) ERR_INVALID_PLOT)
    (asserts! (>= need-level u1) ERR_INVALID_PLOT)
    (asserts! (<= need-level u10) ERR_INVALID_PLOT)
    
    (let (
      (season (var-get current-season))
      (member-profile (map-get? member-profiles { member: tx-sender }))
    )
      (asserts! (is-some member-profile) ERR_UNAUTHORIZED)
      (asserts! (>= (get participation-score (unwrap-panic member-profile)) MIN_PARTICIPATION_SCORE) ERR_INSUFFICIENT_PARTICIPATION)
      
      (map-set allocation-requests
        { member: tx-sender, season: season }
        {
          requested-plots: requested-plots,
          need-level: need-level,
          request-date: burn-block-height,
          approved: false,
          family-size: family-size
        }
      )
      
      ;; Update season stats
      (let (
        (stats (default-to
          { total-requests: u0, approved-requests: u0, start-block: burn-block-height, end-block: (+ burn-block-height u10080), active: true }
          (map-get? season-stats { season: season })
        ))
      )
        (map-set season-stats
          { season: season }
          (merge stats { total-requests: (+ (get total-requests stats) u1) })
        )
      )
      
      (update-member-activity tx-sender)
      (ok true)
    )
  )
)

(define-public (update-participation-score (member principal) (new-score uint))
  (begin
    (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
    (let (
      (profile (unwrap! (map-get? member-profiles { member: member }) ERR_UNAUTHORIZED))
    )
      (map-set member-profiles
        { member: member }
        (merge profile { participation-score: new-score, last-activity: burn-block-height })
      )
      (ok true)
    )
  )
)

(define-public (release-plot (plot-id uint))
  (begin
    (let (
      (plot (unwrap! (map-get? plots { plot-id: plot-id }) ERR_PLOT_NOT_FOUND))
    )
      (asserts! (is-some (get owner plot)) ERR_PLOT_NOT_AVAILABLE)
      (asserts! (or (is-admin tx-sender) (is-eq tx-sender (unwrap-panic (get owner plot)))) ERR_UNAUTHORIZED)
      
      ;; Release the plot
      (map-set plots
        { plot-id: plot-id }
        (merge plot {
          allocated: false,
          owner: none,
          season-allocated: u0,
          allocation-date: u0
        })
      )
      
      ;; Update member profile if not admin action
      (if (not (is-admin tx-sender))
        (let (
          (profile (unwrap-panic (map-get? member-profiles { member: tx-sender })))
        )
          (map-set member-profiles
            { member: tx-sender }
            (merge profile { plots-owned: (- (get plots-owned profile) u1) })
          )
        )
        true
      )
      
      (var-set allocated-plots (- (var-get allocated-plots) u1))
      (ok true)
    )
  )
)

;; Read-Only Functions
(define-read-only (get-plot-info (plot-id uint))
  (map-get? plots { plot-id: plot-id })
)

(define-read-only (get-member-profile (member principal))
  (map-get? member-profiles { member: member })
)

(define-read-only (get-allocation-request (member principal) (season uint))
  (map-get? allocation-requests { member: member, season: season })
)

(define-read-only (get-season-stats (season uint))
  (map-get? season-stats { season: season })
)

(define-read-only (get-current-season)
  (var-get current-season)
)

(define-read-only (get-allocation-score (member principal) (need-level uint))
  (calculate-allocation-score member need-level)
)

(define-read-only (get-available-plots)
  (- (var-get total-plots) (var-get allocated-plots))
)

(define-read-only (get-admin)
  (var-get admin)
)
