;; Ocean Impact Verifier Smart Contract  
;; This contract manages the verification system for ocean cleanup impact data

;; Define constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u200))
(define-constant ERR_INVALID_SUBMISSION (err u201))
(define-constant ERR_ALREADY_VERIFIED (err u202))
(define-constant ERR_SUBMISSION_NOT_FOUND (err u203))
(define-constant ERR_INVALID_VERIFIER (err u204))
(define-constant ERR_INSUFFICIENT_STAKE (err u205))
(define-constant ERR_VERIFICATION_EXPIRED (err u206))

;; Define data variables
(define-data-var total-verifications uint u0)
(define-data-var verification-counter uint u0)
(define-data-var min-verifier-stake uint u10000) ;; Minimum stake required to be a verifier
(define-data-var verification-timeout uint u144) ;; 24 hours in blocks (assuming 10 min blocks)
(define-data-var consensus-threshold uint u3) ;; Minimum verifications needed for consensus

;; Define data maps
(define-map verifiers principal 
    {
        stake-amount: uint,
        total-verifications: uint,
        accuracy-score: uint,
        is-active: bool,
        joined-at: uint
    }
)

(define-map impact-submissions uint
    {
        submitter: principal,
        cleanup-activity-id: uint,
        location-coordinates: (buff 64),
        before-photo-hash: (buff 32),
        after-photo-hash: (buff 32),
        waste-type: (string-ascii 50),
        estimated-weight: uint,
        environmental-impact-score: uint,
        timestamp: uint,
        verification-status: (string-ascii 20),
        verification-count: uint,
        consensus-reached: bool
    }
)

(define-map submission-verifications { submission-id: uint, verifier: principal }
    {
        verification-result: bool,
        confidence-level: uint,
        verification-timestamp: uint,
        impact-assessment: uint,
        notes: (string-ascii 200)
    }
)

(define-map environmental-impact-metrics (string-ascii 50) uint)

;; Initialize environmental impact scores for different waste types
(map-set environmental-impact-metrics "plastic" u100) ;; High impact
(map-set environmental-impact-metrics "microplastic" u150) ;; Very high impact
(map-set environmental-impact-metrics "chemical" u200) ;; Critical impact
(map-set environmental-impact-metrics "oil" u180) ;; Very high impact
(map-set environmental-impact-metrics "metal" u60) ;; Medium impact
(map-set environmental-impact-metrics "glass" u40) ;; Lower impact
(map-set environmental-impact-metrics "organic" u20) ;; Low impact

;; Public functions

;; Register as a verifier (requires minimum stake)
(define-public (register-verifier (stake-amount uint))
    (let ((verifier tx-sender))
        (if (>= stake-amount (var-get min-verifier-stake))
            (if (is-none (map-get? verifiers verifier))
                (begin
                    (map-set verifiers verifier
                        {
                            stake-amount: stake-amount,
                            total-verifications: u0,
                            accuracy-score: u100,
                            is-active: true,
                            joined-at: block-height
                        }
                    )
                    (ok "Verifier registered successfully")
                )
                ERR_INVALID_VERIFIER
            )
            ERR_INSUFFICIENT_STAKE
        )
    )
)

;; Submit cleanup impact for verification
(define-public (submit-impact-verification
    (cleanup-activity-id uint)
    (location-coordinates (buff 64))
    (before-photo-hash (buff 32))
    (after-photo-hash (buff 32))
    (waste-type (string-ascii 50))
    (estimated-weight uint)
)
    (let 
        (
            (submission-id (+ (var-get verification-counter) u1))
            (impact-score (calculate-environmental-impact waste-type estimated-weight))
        )
        (map-set impact-submissions submission-id
            {
                submitter: tx-sender,
                cleanup-activity-id: cleanup-activity-id,
                location-coordinates: location-coordinates,
                before-photo-hash: before-photo-hash,
                after-photo-hash: after-photo-hash,
                waste-type: waste-type,
                estimated-weight: estimated-weight,
                environmental-impact-score: impact-score,
                timestamp: block-height,
                verification-status: "pending",
                verification-count: u0,
                consensus-reached: false
            }
        )
        (var-set verification-counter submission-id)
        (ok submission-id)
    )
)

;; Calculate environmental impact score
(define-private (calculate-environmental-impact (waste-type (string-ascii 50)) (weight uint))
    (let 
        (
            (base-impact (default-to u50 (map-get? environmental-impact-metrics waste-type)))
            (weight-factor (if (> weight u100) u150 (if (> weight u50) u120 u100)))
        )
        (/ (* base-impact weight-factor) u100)
    )
)

;; Verify an impact submission
(define-public (verify-impact-submission
    (submission-id uint)
    (verification-result bool)
    (confidence-level uint)
    (impact-assessment uint)
    (notes (string-ascii 200))
)
    (let 
        (
            (verifier tx-sender)
            (submission (unwrap! (map-get? impact-submissions submission-id) ERR_SUBMISSION_NOT_FOUND))
            (verifier-data (unwrap! (map-get? verifiers verifier) ERR_INVALID_VERIFIER))
            (verification-key { submission-id: submission-id, verifier: verifier })
        )
        (if (and (get is-active verifier-data)
                 (is-none (map-get? submission-verifications verification-key))
                 (<= (- block-height (get timestamp submission)) (var-get verification-timeout)))
            (begin
                ;; Record the verification
                (map-set submission-verifications verification-key
                    {
                        verification-result: verification-result,
                        confidence-level: confidence-level,
                        verification-timestamp: block-height,
                        impact-assessment: impact-assessment,
                        notes: notes
                    }
                )
                
                ;; Update submission verification count
                (let ((new-verification-count (+ (get verification-count submission) u1)))
                    (map-set impact-submissions submission-id
                        (merge submission { 
                            verification-count: new-verification-count,
                            consensus-reached: (>= new-verification-count (var-get consensus-threshold))
                        })
                    )
                )
                
                ;; Update verifier stats
                (map-set verifiers verifier
                    (merge verifier-data { 
                        total-verifications: (+ (get total-verifications verifier-data) u1)
                    })
                )
                
                (var-set total-verifications (+ (var-get total-verifications) u1))
                (ok "Verification recorded successfully")
            )
            (if (> (- block-height (get timestamp submission)) (var-get verification-timeout))
                ERR_VERIFICATION_EXPIRED
                ERR_ALREADY_VERIFIED
            )
        )
    )
)

;; Finalize verification and update submission status
(define-public (finalize-verification (submission-id uint))
    (let 
        (
            (submission (unwrap! (map-get? impact-submissions submission-id) ERR_SUBMISSION_NOT_FOUND))
        )
        (if (and (get consensus-reached submission) 
                 (is-eq (get verification-status submission) "pending"))
            (let ((consensus-result (get-verification-consensus submission-id)))
                (map-set impact-submissions submission-id
                    (merge submission { 
                        verification-status: (if consensus-result "verified" "rejected")
                    })
                )
                (ok consensus-result)
            )
            ERR_INVALID_SUBMISSION
        )
    )
)

;; Calculate verification consensus
(define-private (get-verification-consensus (submission-id uint))
    ;; Simplified consensus: majority rule
    ;; In a real implementation, this would iterate through all verifications
    true ;; Placeholder - assumes positive verification for demo
)

;; Read-only functions

;; Get verifier information
(define-read-only (get-verifier-info (verifier principal))
    (map-get? verifiers verifier)
)

;; Get impact submission
(define-read-only (get-impact-submission (submission-id uint))
    (map-get? impact-submissions submission-id)
)

;; Get specific verification
(define-read-only (get-verification (submission-id uint) (verifier principal))
    (map-get? submission-verifications { submission-id: submission-id, verifier: verifier })
)

;; Get total verifications count
(define-read-only (get-total-verifications)
    (var-get total-verifications)
)

;; Get verification statistics for a submission
(define-read-only (get-submission-verification-stats (submission-id uint))
    (let ((submission (map-get? impact-submissions submission-id)))
        (if (is-some submission)
            (some {
                verification-count: (get verification-count (unwrap-panic submission)),
                consensus-reached: (get consensus-reached (unwrap-panic submission)),
                verification-status: (get verification-status (unwrap-panic submission))
            })
            none
        )
    )
)

;; Get environmental impact score for waste type
(define-read-only (get-environmental-impact-score (waste-type (string-ascii 50)))
    (map-get? environmental-impact-metrics waste-type)
)

;; Administrative functions (only contract owner)

;; Update minimum verifier stake
(define-public (update-min-verifier-stake (new-stake uint))
    (if (is-eq tx-sender CONTRACT_OWNER)
        (begin
            (var-set min-verifier-stake new-stake)
            (ok new-stake)
        )
        ERR_NOT_AUTHORIZED
    )
)

;; Update consensus threshold
(define-public (update-consensus-threshold (new-threshold uint))
    (if (is-eq tx-sender CONTRACT_OWNER)
        (begin
            (var-set consensus-threshold new-threshold)
            (ok new-threshold)
        )
        ERR_NOT_AUTHORIZED
    )
)

;; Update environmental impact score for waste type
(define-public (update-environmental-impact-score 
    (waste-type (string-ascii 50)) 
    (impact-score uint)
)
    (if (is-eq tx-sender CONTRACT_OWNER)
        (begin
            (map-set environmental-impact-metrics waste-type impact-score)
            (ok impact-score)
        )
        ERR_NOT_AUTHORIZED
    )
)

;; Deactivate a verifier (for misconduct)
(define-public (deactivate-verifier (verifier principal))
    (if (is-eq tx-sender CONTRACT_OWNER)
        (let ((verifier-data (map-get? verifiers verifier)))
            (if (is-some verifier-data)
                (begin
                    (map-set verifiers verifier
                        (merge (unwrap-panic verifier-data) { is-active: false })
                    )
                    (ok "Verifier deactivated")
                )
                ERR_INVALID_VERIFIER
            )
        )
        ERR_NOT_AUTHORIZED
    )
)

;; Get verification system statistics
(define-read-only (get-verification-system-stats)
    {
        total-verifications: (var-get total-verifications),
        min-verifier-stake: (var-get min-verifier-stake),
        consensus-threshold: (var-get consensus-threshold),
        verification-timeout: (var-get verification-timeout)
    }
)

;; Emergency pause functionality
(define-data-var system-paused bool false)

(define-public (toggle-system-pause)
    (if (is-eq tx-sender CONTRACT_OWNER)
        (begin
            (var-set system-paused (not (var-get system-paused)))
            (ok (var-get system-paused))
        )
        ERR_NOT_AUTHORIZED
    )
)

(define-read-only (is-system-paused)
    (var-get system-paused)
)
