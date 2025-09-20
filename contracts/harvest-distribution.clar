;; Community Garden Harvest Distribution Contract
;; Transparent distribution of communal harvests to participants

;; Constants
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_HARVEST_NOT_FOUND (err u201))
(define-constant ERR_INSUFFICIENT_HARVEST (err u202))
(define-constant ERR_INVALID_DISTRIBUTION (err u203))
(define-constant ERR_ALREADY_CLAIMED (err u204))
(define-constant ERR_NOT_ELIGIBLE (err u205))
(define-constant ERR_INVALID_HARVEST (err u206))
(define-constant MIN_CONTRIBUTION_SCORE u5)
(define-constant HARVEST_EXPIRY_BLOCKS u4320) ;; Approximately 1 month

;; Data Variables
(define-data-var harvest-counter uint u0)
(define-data-var current-season uint u1)
(define-data-var admin principal tx-sender)
(define-data-var total-distributed uint u0)

;; Data Maps
(define-map harvests
  { harvest-id: uint }
  {
    crop-type: (string-ascii 50),
    quantity: uint,
    quality-score: uint,
    harvest-date: uint,
    contributor: principal,
    distributed: bool,
    expires-at: uint,
    season: uint,
    location: (string-ascii 100)
  }
)

(define-map member-contributions
  { member: principal, season: uint }
  {
    total-contributed: uint,
    contribution-score: uint,
    last-contribution: uint,
    harvest-count: uint,
    quality-average: uint
  }
)

(define-map distribution-shares
  { member: principal, harvest-id: uint }
  {
    allocated-share: uint,
    claimed: bool,
    claim-date: uint,
    share-percentage: uint
  }
)

(define-map harvest-pools
  { season: uint, crop-type: (string-ascii 50) }
  {
    total-quantity: uint,
    total-contributors: uint,
    distribution-complete: bool,
    pool-created: uint,
    avg-quality: uint
  }
)

(define-map seasonal-rewards
  { member: principal, season: uint }
  {
    total-received: uint,
    total-claimed: uint,
    reward-score: uint,
    last-claim: uint,
    eligible-harvests: uint
  }
)

(define-map crop-preferences
  { member: principal }
  {
    preferred-crops: (list 10 (string-ascii 50)),
    dietary-restrictions: (string-ascii 200),
    household-size: uint,
    updated: uint
  }
)

;; Private Functions
(define-private (is-admin (user principal))
  (is-eq user (var-get admin))
)

(define-private (calculate-member-score (member principal) (season uint))
  (let (
    (contribution (default-to
      { total-contributed: u0, contribution-score: u0, last-contribution: u0, harvest-count: u0, quality-average: u0 }
      (map-get? member-contributions { member: member, season: season })
    ))
  )
  (+ 
    (get contribution-score contribution)
    (* (get harvest-count contribution) u2)
    (if (> (get quality-average contribution) u7) u10 u0)
  )
  )
)

(define-private (update-harvest-pool (season uint) (crop-type (string-ascii 50)) (quantity uint) (quality uint))
  (let (
    (current-pool (default-to
      { total-quantity: u0, total-contributors: u0, distribution-complete: false, pool-created: u0, avg-quality: u0 }
      (map-get? harvest-pools { season: season, crop-type: crop-type })
    ))
    (new-total-quantity (+ (get total-quantity current-pool) quantity))
    (new-contributors (+ (get total-contributors current-pool) u1))
    (new-avg-quality (/ (+ (* (get avg-quality current-pool) (get total-contributors current-pool)) quality) new-contributors))
  )
  (map-set harvest-pools
    { season: season, crop-type: crop-type }
    (merge current-pool {
      total-quantity: new-total-quantity,
      total-contributors: new-contributors,
      avg-quality: new-avg-quality
    })
  )
  )
)

(define-private (calculate-distribution-share (member principal) (harvest-id uint))
  (let (
    (harvest (unwrap-panic (map-get? harvests { harvest-id: harvest-id })))
    (member-score (calculate-member-score member (get season harvest)))
    (base-share (if (> member-score u0) (/ u100 member-score) u5))
    (quality-bonus (if (>= (get quality-score harvest) u8) u2 u0))
  )
  (+ base-share quality-bonus)
  )
)

;; Public Functions - Admin Only
(define-public (start-distribution-season)
  (begin
    (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
    (var-set current-season (+ (var-get current-season) u1))
    (var-set total-distributed u0)
    (ok (var-get current-season))
  )
)

(define-public (approve-harvest-distribution (harvest-id uint))
  (begin
    (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
    (let (
      (harvest (unwrap! (map-get? harvests { harvest-id: harvest-id }) ERR_HARVEST_NOT_FOUND))
    )
      (asserts! (not (get distributed harvest)) ERR_ALREADY_CLAIMED)
      (map-set harvests
        { harvest-id: harvest-id }
        (merge harvest { distributed: true })
      )
      (var-set total-distributed (+ (var-get total-distributed) (get quantity harvest)))
      (ok true)
    )
  )
)

(define-public (set-harvest-expiry (harvest-id uint) (expiry-blocks uint))
  (begin
    (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
    (let (
      (harvest (unwrap! (map-get? harvests { harvest-id: harvest-id }) ERR_HARVEST_NOT_FOUND))
    )
      (map-set harvests
        { harvest-id: harvest-id }
        (merge harvest { expires-at: (+ burn-block-height expiry-blocks) })
      )
      (ok true)
    )
  )
)

;; Public Functions - Member Functions
(define-public (contribute-harvest (crop-type (string-ascii 50)) (quantity uint) (quality-score uint) (location (string-ascii 100)))
  (begin
    (asserts! (> quantity u0) ERR_INVALID_HARVEST)
    (asserts! (and (>= quality-score u1) (<= quality-score u10)) ERR_INVALID_HARVEST)
    
    (let (
      (harvest-id (+ (var-get harvest-counter) u1))
      (season (var-get current-season))
    )
      ;; Create harvest entry
      (map-set harvests
        { harvest-id: harvest-id }
        {
          crop-type: crop-type,
          quantity: quantity,
          quality-score: quality-score,
          harvest-date: burn-block-height,
          contributor: tx-sender,
          distributed: false,
          expires-at: (+ burn-block-height HARVEST_EXPIRY_BLOCKS),
          season: season,
          location: location
        }
      )
      
      ;; Update member contributions
      (let (
        (current-contribution (default-to
          { total-contributed: u0, contribution-score: u0, last-contribution: u0, harvest-count: u0, quality-average: u0 }
          (map-get? member-contributions { member: tx-sender, season: season })
        ))
        (new-harvest-count (+ (get harvest-count current-contribution) u1))
        (new-avg-quality (/ (+ (* (get quality-average current-contribution) (get harvest-count current-contribution)) quality-score) new-harvest-count))
      )
        (map-set member-contributions
          { member: tx-sender, season: season }
          (merge current-contribution {
            total-contributed: (+ (get total-contributed current-contribution) quantity),
            contribution-score: (+ (get contribution-score current-contribution) (* quality-score u2)),
            last-contribution: burn-block-height,
            harvest-count: new-harvest-count,
            quality-average: new-avg-quality
          })
        )
      )
      
      ;; Update harvest pool
      (update-harvest-pool season crop-type quantity quality-score)
      
      (var-set harvest-counter harvest-id)
      (ok harvest-id)
    )
  )
)

(define-public (claim-harvest-share (harvest-id uint))
  (begin
    (let (
      (harvest (unwrap! (map-get? harvests { harvest-id: harvest-id }) ERR_HARVEST_NOT_FOUND))
      (existing-share (map-get? distribution-shares { member: tx-sender, harvest-id: harvest-id }))
    )
      (asserts! (get distributed harvest) ERR_INVALID_DISTRIBUTION)
      (asserts! (< burn-block-height (get expires-at harvest)) ERR_INVALID_HARVEST)
      (asserts! (is-none existing-share) ERR_ALREADY_CLAIMED)
      
      ;; Check eligibility
      (let (
        (member-contribution (map-get? member-contributions { member: tx-sender, season: (get season harvest) }))
      )
        (asserts! (is-some member-contribution) ERR_NOT_ELIGIBLE)
        (asserts! (>= (get contribution-score (unwrap-panic member-contribution)) MIN_CONTRIBUTION_SCORE) ERR_NOT_ELIGIBLE)
        
        ;; Calculate and allocate share
        (let (
          (share-percentage (calculate-distribution-share tx-sender harvest-id))
          (allocated-amount (/ (* (get quantity harvest) share-percentage) u100))
        )
          (asserts! (> allocated-amount u0) ERR_INSUFFICIENT_HARVEST)
          
          (map-set distribution-shares
            { member: tx-sender, harvest-id: harvest-id }
            {
              allocated-share: allocated-amount,
              claimed: true,
              claim-date: burn-block-height,
              share-percentage: share-percentage
            }
          )
          
          ;; Update seasonal rewards
          (let (
            (current-rewards (default-to
              { total-received: u0, total-claimed: u0, reward-score: u0, last-claim: u0, eligible-harvests: u0 }
              (map-get? seasonal-rewards { member: tx-sender, season: (get season harvest) })
            ))
          )
            (map-set seasonal-rewards
              { member: tx-sender, season: (get season harvest) }
              (merge current-rewards {
                total-received: (+ (get total-received current-rewards) allocated-amount),
                total-claimed: (+ (get total-claimed current-rewards) u1),
                last-claim: burn-block-height,
                eligible-harvests: (+ (get eligible-harvests current-rewards) u1)
              })
            )
          )
          
          (ok allocated-amount)
        )
      )
    )
  )
)

(define-public (update-crop-preferences (preferred-crops (list 10 (string-ascii 50))) (dietary-restrictions (string-ascii 200)) (household-size uint))
  (begin
    (asserts! (> household-size u0) ERR_INVALID_HARVEST)
    (map-set crop-preferences
      { member: tx-sender }
      {
        preferred-crops: preferred-crops,
        dietary-restrictions: dietary-restrictions,
        household-size: household-size,
        updated: burn-block-height
      }
    )
    (ok true)
  )
)

(define-public (rate-harvest-quality (harvest-id uint) (rating uint))
  (begin
    (asserts! (and (>= rating u1) (<= rating u10)) ERR_INVALID_HARVEST)
    (let (
      (harvest (unwrap! (map-get? harvests { harvest-id: harvest-id }) ERR_HARVEST_NOT_FOUND))
      (member-share (map-get? distribution-shares { member: tx-sender, harvest-id: harvest-id }))
    )
      (asserts! (is-some member-share) ERR_NOT_ELIGIBLE)
      (asserts! (get claimed (unwrap-panic member-share)) ERR_NOT_ELIGIBLE)
      
      ;; Update harvest quality based on community ratings
      (let (
        (current-quality (get quality-score harvest))
        (updated-quality (/ (+ current-quality rating) u2))
      )
        (map-set harvests
          { harvest-id: harvest-id }
          (merge harvest { quality-score: updated-quality })
        )
      )
      
      (ok true)
    )
  )
)

;; Read-Only Functions
(define-read-only (get-harvest-info (harvest-id uint))
  (map-get? harvests { harvest-id: harvest-id })
)

(define-read-only (get-member-contributions (member principal) (season uint))
  (map-get? member-contributions { member: member, season: season })
)

(define-read-only (get-distribution-share (member principal) (harvest-id uint))
  (map-get? distribution-shares { member: member, harvest-id: harvest-id })
)

(define-read-only (get-harvest-pool (season uint) (crop-type (string-ascii 50)))
  (map-get? harvest-pools { season: season, crop-type: crop-type })
)

(define-read-only (get-seasonal-rewards (member principal) (season uint))
  (map-get? seasonal-rewards { member: member, season: season })
)

(define-read-only (get-crop-preferences (member principal))
  (map-get? crop-preferences { member: member })
)

(define-read-only (get-current-season)
  (var-get current-season)
)

(define-read-only (get-total-distributed)
  (var-get total-distributed)
)

(define-read-only (get-harvest-counter)
  (var-get harvest-counter)
)

(define-read-only (calculate-eligible-share (member principal) (harvest-id uint))
  (calculate-distribution-share member harvest-id)
)

(define-read-only (get-admin)
  (var-get admin)
)
