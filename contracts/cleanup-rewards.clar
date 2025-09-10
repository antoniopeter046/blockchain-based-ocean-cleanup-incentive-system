;; Ocean Cleanup Rewards Smart Contract
;; This contract manages the reward distribution system for ocean cleanup activities

;; Define constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_INVALID_AMOUNT (err u101))
(define-constant ERR_INSUFFICIENT_BALANCE (err u102))
(define-constant ERR_ACTIVITY_NOT_FOUND (err u103))
(define-constant ERR_ALREADY_REWARDED (err u104))
(define-constant ERR_INVALID_PARTICIPANT (err u105))

;; Define data variables
(define-data-var total-reward-pool uint u100000000) ;; 100M STX initially
(define-data-var total-activities-logged uint u0)
(define-data-var base-reward-amount uint u1000) ;; 1000 micro STX base reward
(define-data-var cleanup-activity-counter uint u0)

;; Define data maps
(define-map participants principal 
    {
        total-cleanups: uint,
        total-rewards: uint,
        reputation-score: uint,
        last-activity: uint,
        is-active: bool
    }
)

(define-map cleanup-activities uint
    {
        participant: principal,
        location-hash: (buff 32),
        waste-amount: uint,
        waste-type: (string-ascii 50),
        timestamp: uint,
        verified: bool,
        reward-amount: uint,
        rewarded: bool
    }
)

(define-map reward-multipliers (string-ascii 50) uint)

;; Initialize reward multipliers for different waste types
(map-set reward-multipliers "plastic" u150) ;; 1.5x multiplier
(map-set reward-multipliers "metal" u120) ;; 1.2x multiplier
(map-set reward-multipliers "glass" u110) ;; 1.1x multiplier
(map-set reward-multipliers "organic" u80) ;; 0.8x multiplier
(map-set reward-multipliers "chemical" u200) ;; 2.0x multiplier
(map-set reward-multipliers "mixed" u100) ;; 1.0x multiplier

;; Public functions

;; Register a new participant
(define-public (register-participant)
    (let ((participant tx-sender))
        (if (is-some (map-get? participants participant))
            (err ERR_INVALID_PARTICIPANT)
            (begin
                (map-set participants participant
                    {
                        total-cleanups: u0,
                        total-rewards: u0,
                        reputation-score: u100,
                        last-activity: block-height,
                        is-active: true
                    }
                )
                (ok "Participant registered successfully")
            )
        )
    )
)

;; Log a cleanup activity
(define-public (log-cleanup-activity 
    (location-hash (buff 32))
    (waste-amount uint) 
    (waste-type (string-ascii 50))
)
    (let 
        (
            (activity-id (+ (var-get cleanup-activity-counter) u1))
            (participant tx-sender)
        )
        (if (is-none (map-get? participants participant))
            (err ERR_INVALID_PARTICIPANT)
            (begin
                (map-set cleanup-activities activity-id
                    {
                        participant: participant,
                        location-hash: location-hash,
                        waste-amount: waste-amount,
                        waste-type: waste-type,
                        timestamp: block-height,
                        verified: false,
                        reward-amount: u0,
                        rewarded: false
                    }
                )
                (var-set cleanup-activity-counter activity-id)
                (var-set total-activities-logged (+ (var-get total-activities-logged) u1))
                (ok activity-id)
            )
        )
    )
)

;; Calculate reward amount based on waste amount and type
(define-private (calculate-reward (waste-amount uint) (waste-type (string-ascii 50)))
    (let 
        (
            (base-reward (var-get base-reward-amount))
            (multiplier (default-to u100 (map-get? reward-multipliers waste-type)))
        )
        (/ (* (* base-reward waste-amount) multiplier) u100)
    )
)

;; Verify and approve cleanup activity (only authorized verifiers can call this)
(define-public (verify-cleanup-activity (activity-id uint))
    (let 
        (
            (activity (unwrap! (map-get? cleanup-activities activity-id) ERR_ACTIVITY_NOT_FOUND))
            (reward-amount (calculate-reward (get waste-amount activity) (get waste-type activity)))
        )
        (if (is-eq tx-sender CONTRACT_OWNER) ;; Simple authorization check
            (begin
                (map-set cleanup-activities activity-id
                    (merge activity { verified: true, reward-amount: reward-amount })
                )
                (ok reward-amount)
            )
            ERR_NOT_AUTHORIZED
        )
    )
)

;; Distribute reward to participant
(define-public (distribute-reward (activity-id uint))
    (let 
        (
            (activity (unwrap! (map-get? cleanup-activities activity-id) ERR_ACTIVITY_NOT_FOUND))
            (participant (get participant activity))
            (reward-amount (get reward-amount activity))
            (current-participant (unwrap! (map-get? participants participant) ERR_INVALID_PARTICIPANT))
        )
        (if (and (get verified activity) (not (get rewarded activity)) (> reward-amount u0))
            (if (<= reward-amount (var-get total-reward-pool))
                (begin
                    ;; Update activity as rewarded
                    (map-set cleanup-activities activity-id
                        (merge activity { rewarded: true })
                    )
                    
                    ;; Update participant stats
                    (map-set participants participant
                        {
                            total-cleanups: (+ (get total-cleanups current-participant) u1),
                            total-rewards: (+ (get total-rewards current-participant) reward-amount),
                            reputation-score: (+ (get reputation-score current-participant) u10),
                            last-activity: block-height,
                            is-active: true
                        }
                    )
                    
                    ;; Update reward pool
                    (var-set total-reward-pool (- (var-get total-reward-pool) reward-amount))
                    
                    (ok reward-amount)
                )
                ERR_INSUFFICIENT_BALANCE
            )
            ERR_ALREADY_REWARDED
        )
    )
)

;; Get participant information
(define-read-only (get-participant-info (participant principal))
    (map-get? participants participant)
)

;; Get cleanup activity information
(define-read-only (get-cleanup-activity (activity-id uint))
    (map-get? cleanup-activities activity-id)
)

;; Get total reward pool
(define-read-only (get-total-reward-pool)
    (var-get total-reward-pool)
)

;; Get total activities logged
(define-read-only (get-total-activities)
    (var-get total-activities-logged)
)

;; Get base reward amount
(define-read-only (get-base-reward-amount)
    (var-get base-reward-amount)
)

;; Get reward multiplier for waste type
(define-read-only (get-waste-type-multiplier (waste-type (string-ascii 50)))
    (map-get? reward-multipliers waste-type)
)

;; Administrative functions (only contract owner)

;; Add funds to reward pool
(define-public (add-to-reward-pool (amount uint))
    (if (is-eq tx-sender CONTRACT_OWNER)
        (begin
            (var-set total-reward-pool (+ (var-get total-reward-pool) amount))
            (ok (var-get total-reward-pool))
        )
        ERR_NOT_AUTHORIZED
    )
)

;; Update base reward amount
(define-public (update-base-reward (new-amount uint))
    (if (is-eq tx-sender CONTRACT_OWNER)
        (begin
            (var-set base-reward-amount new-amount)
            (ok new-amount)
        )
        ERR_NOT_AUTHORIZED
    )
)

;; Update waste type multiplier
(define-public (update-waste-multiplier (waste-type (string-ascii 50)) (multiplier uint))
    (if (is-eq tx-sender CONTRACT_OWNER)
        (begin
            (map-set reward-multipliers waste-type multiplier)
            (ok multiplier)
        )
        ERR_NOT_AUTHORIZED
    )
)

;; Get participant leaderboard data (top performers)
(define-read-only (get-participant-summary (participant principal))
    (let ((participant-data (map-get? participants participant)))
        (if (is-some participant-data)
            (some {
                participant: participant,
                total-cleanups: (get total-cleanups (unwrap-panic participant-data)),
                total-rewards: (get total-rewards (unwrap-panic participant-data)),
                reputation-score: (get reputation-score (unwrap-panic participant-data))
            })
            none
        )
    )
)

;; Emergency pause function
(define-data-var contract-paused bool false)

(define-public (toggle-contract-pause)
    (if (is-eq tx-sender CONTRACT_OWNER)
        (begin
            (var-set contract-paused (not (var-get contract-paused)))
            (ok (var-get contract-paused))
        )
        ERR_NOT_AUTHORIZED
    )
)

(define-read-only (is-contract-paused)
    (var-get contract-paused)
)
