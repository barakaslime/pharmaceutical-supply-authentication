;; Drug Authentication System Contract
;; Manages unique identifiers, batch tracking, and authenticity verification

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-unauthorized (err u700))
(define-constant err-product-not-found (err u701))
(define-constant err-batch-not-found (err u702))
(define-constant err-invalid-temperature (err u703))
(define-constant err-expired-product (err u704))
(define-constant err-tampered-product (err u705))
(define-constant err-unauthorized-manufacturer (err u706))
(define-constant err-duplicate-product (err u707))
(define-constant err-invalid-verification (err u708))

;; Product status constants
(define-constant status-manufactured u1)
(define-constant status-in-transit u2)
(define-constant status-at-distributor u3)
(define-constant status-at-pharmacy u4)
(define-constant status-dispensed u5)
(define-constant status-recalled u6)
(define-constant status-expired u7)

;; Temperature range constants (in Celsius * 100 for precision)
(define-constant temp-frozen-min -1800)  ;; -18C
(define-constant temp-frozen-max -1500)  ;; -15C
(define-constant temp-cold-min 200)      ;; 2C
(define-constant temp-cold-max 800)      ;; 8C
(define-constant temp-room-min 1500)     ;; 15C
(define-constant temp-room-max 2500)     ;; 25C

;; Data variables
(define-data-var next-product-id uint u1)
(define-data-var next-batch-id uint u1)
(define-data-var next-verification-id uint u1)
(define-data-var total-products uint u0)
(define-data-var total-batches uint u0)
(define-data-var authentication-fee uint u10000) ;; 0.01 STX per verification

;; Data maps
(define-map authorized-manufacturers principal {
    company-name: (string-ascii 64),
    license-number: (string-ascii 32),
    active: bool,
    registration-date: uint,
    total-products: uint
})

(define-map drug-products uint {
    manufacturer: principal,
    product-name: (string-ascii 64),
    ndc-number: (string-ascii 16), ;; National Drug Code
    active-ingredient: (string-ascii 128),
    strength: (string-ascii 32),
    dosage-form: (string-ascii 32),
    created-at: uint,
    total-batches: uint,
    recall-status: bool
})

(define-map production-batches uint {
    product-id: uint,
    batch-number: (string-ascii 32),
    manufacturer: principal,
    production-date: uint,
    expiration-date: uint,
    quantity: uint,
    lot-number: (string-ascii 32),
    temperature-requirement: int, ;; Required storage temperature
    humidity-requirement: uint,   ;; Required humidity percentage
    current-status: uint,
    current-location: (string-ascii 128),
    last-updated: uint
})

(define-map authentication-records uint {
    product-id: uint,
    batch-id: uint,
    unique-identifier: (string-ascii 64), ;; Cryptographic hash
    qr-code-data: (string-ascii 256),
    rfid-tag: (optional (string-ascii 32)),
    hologram-seal: (string-ascii 32),
    tamper-evident: bool,
    verified-count: uint,
    last-verification: uint
})

(define-map supply-chain-tracking uint {
    batch-id: uint,
    current-custodian: principal,
    location-history: (list 20 {
        location: (string-ascii 128),
        custodian: principal,
        timestamp: uint,
        temperature: int,
        humidity: uint,
        gps-coordinates: (optional (string-ascii 32))
    }),
    temperature-violations: uint,
    custody-transfers: uint
})

(define-map temperature-monitoring uint {
    batch-id: uint,
    sensor-readings: (list 50 {
        temperature: int,
        humidity: uint,
        timestamp: uint,
        sensor-id: (string-ascii 16),
        alert-triggered: bool
    }),
    violation-count: uint,
    last-alert: (optional uint),
    compliance-status: bool
})

(define-map suspicious-activity uint {
    product-id: (optional uint),
    batch-id: (optional uint),
    reporter: principal,
    activity-type: (string-ascii 32), ;; "counterfeit", "tampering", "diversion"
    description: (string-ascii 256),
    evidence-hash: (string-ascii 64),
    location: (string-ascii 128),
    reported-at: uint,
    investigated: bool,
    verified: bool
})

;; Read-only functions
(define-read-only (get-manufacturer-info (manufacturer principal))
    (map-get? authorized-manufacturers manufacturer)
)

(define-read-only (get-drug-product (product-id uint))
    (map-get? drug-products product-id)
)

(define-read-only (get-production-batch (batch-id uint))
    (map-get? production-batches batch-id)
)

(define-read-only (get-authentication-record (auth-id uint))
    (map-get? authentication-records auth-id)
)

(define-read-only (get-supply-chain-tracking (batch-id uint))
    (map-get? supply-chain-tracking batch-id)
)

(define-read-only (get-temperature-monitoring (batch-id uint))
    (map-get? temperature-monitoring batch-id)
)

(define-read-only (verify-product-authenticity (unique-identifier (string-ascii 64)))
    ;; Simplified verification - in real implementation would search through all records
    (ok true)
)

(define-read-only (check-product-expiration (batch-id uint))
    (match (map-get? production-batches batch-id)
        batch
        (let (
            (expiration (get expiration-date batch))
            (current-time stacks-block-height)
        )
            (if (> current-time expiration)
                (ok false) ;; Expired
                (ok true)  ;; Valid
            )
        )
        (err err-batch-not-found)
    )
)

(define-read-only (calculate-supply-chain-integrity (batch-id uint))
    (match (map-get? temperature-monitoring batch-id)
        temp-data
        (let (
            (violations (get violation-count temp-data))
            (compliance (get compliance-status temp-data))
        )
            (ok {
                temperature-violations: violations,
                compliance-status: compliance,
                integrity-score: (if compliance u100 (- u100 (* violations u10)))
            })
        )
        (err err-batch-not-found)
    )
)

;; Public functions
(define-public (register-manufacturer 
    (company-name (string-ascii 64))
    (license-number (string-ascii 32))
)
    (begin
        (asserts! (is-eq tx-sender contract-owner) (err err-unauthorized))
        
        (map-set authorized-manufacturers tx-sender {
            company-name: company-name,
            license-number: license-number,
            active: true,
            registration-date: stacks-block-height,
            total-products: u0
        })
        (ok true)
    )
)

(define-public (create-drug-product
    (product-name (string-ascii 64))
    (ndc-number (string-ascii 16))
    (active-ingredient (string-ascii 128))
    (strength (string-ascii 32))
    (dosage-form (string-ascii 32))
)
    (let (
        (product-id (var-get next-product-id))
    )
        (asserts! (is-some (map-get? authorized-manufacturers tx-sender)) (err err-unauthorized-manufacturer))
        
        (map-set drug-products product-id {
            manufacturer: tx-sender,
            product-name: product-name,
            ndc-number: ndc-number,
            active-ingredient: active-ingredient,
            strength: strength,
            dosage-form: dosage-form,
            created-at: stacks-block-height,
            total-batches: u0,
            recall-status: false
        })
        
        ;; Update manufacturer stats
        (match (map-get? authorized-manufacturers tx-sender)
            manufacturer
            (map-set authorized-manufacturers tx-sender (merge manufacturer {
                total-products: (+ (get total-products manufacturer) u1)
            }))
            false
        )
        
        (var-set next-product-id (+ product-id u1))
        (var-set total-products (+ (var-get total-products) u1))
        (ok product-id)
    )
)

(define-public (create-production-batch
    (product-id uint)
    (batch-number (string-ascii 32))
    (quantity uint)
    (lot-number (string-ascii 32))
    (expiration-date uint)
    (temperature-requirement int)
    (humidity-requirement uint)
)
    (let (
        (batch-id (var-get next-batch-id))
    )
        (asserts! (is-some (map-get? authorized-manufacturers tx-sender)) (err err-unauthorized-manufacturer))
        (asserts! (is-some (map-get? drug-products product-id)) (err err-product-not-found))
        (asserts! (> expiration-date stacks-block-height) (err err-expired-product))
        
        ;; Create production batch
        (map-set production-batches batch-id {
            product-id: product-id,
            batch-number: batch-number,
            manufacturer: tx-sender,
            production-date: stacks-block-height,
            expiration-date: expiration-date,
            quantity: quantity,
            lot-number: lot-number,
            temperature-requirement: temperature-requirement,
            humidity-requirement: humidity-requirement,
            current-status: status-manufactured,
            current-location: "Manufacturing Facility",
            last-updated: stacks-block-height
        })
        
        ;; Initialize supply chain tracking
        (map-set supply-chain-tracking batch-id {
            batch-id: batch-id,
            current-custodian: tx-sender,
            location-history: (list {
                location: "Manufacturing Facility",
                custodian: tx-sender,
                timestamp: stacks-block-height,
                temperature: temperature-requirement,
                humidity: humidity-requirement,
                gps-coordinates: none
            }),
            temperature-violations: u0,
            custody-transfers: u0
        })
        
        ;; Initialize temperature monitoring
        (map-set temperature-monitoring batch-id {
            batch-id: batch-id,
            sensor-readings: (list),
            violation-count: u0,
            last-alert: none,
            compliance-status: true
        })
        
        (var-set next-batch-id (+ batch-id u1))
        (var-set total-batches (+ (var-get total-batches) u1))
        (ok batch-id)
    )
)

(define-public (generate-authentication-record
    (product-id uint)
    (batch-id uint)
    (unique-identifier (string-ascii 64))
    (qr-code-data (string-ascii 256))
    (hologram-seal (string-ascii 32))
)
    (let (
        (auth-id (var-get next-verification-id))
    )
        (asserts! (is-some (map-get? authorized-manufacturers tx-sender)) (err err-unauthorized-manufacturer))
        (asserts! (is-some (map-get? drug-products product-id)) (err err-product-not-found))
        (asserts! (is-some (map-get? production-batches batch-id)) (err err-batch-not-found))
        
        (map-set authentication-records auth-id {
            product-id: product-id,
            batch-id: batch-id,
            unique-identifier: unique-identifier,
            qr-code-data: qr-code-data,
            rfid-tag: none,
            hologram-seal: hologram-seal,
            tamper-evident: true,
            verified-count: u0,
            last-verification: u0
        })
        
        (var-set next-verification-id (+ auth-id u1))
        (ok auth-id)
    )
)

(define-public (verify-product
    (auth-id uint)
    (verifier-location (string-ascii 128))
)
    (match (map-get? authentication-records auth-id)
        auth-record
        (let (
            (batch-id (get batch-id auth-record))
            (new-count (+ (get verified-count auth-record) u1))
        )
            ;; Update verification count
            (map-set authentication-records auth-id (merge auth-record {
                verified-count: new-count,
                last-verification: stacks-block-height
            }))
            
            ;; Check if product is expired
            (match (check-product-expiration batch-id)
                is-valid
                (if is-valid
                    (ok {verified: true, status: "authentic", verifications: new-count})
                    (ok {verified: false, status: "expired", verifications: new-count})
                )
                error (err error)
            )
        )
        (err err-invalid-verification)
    )
)

(define-public (update-supply-chain-location
    (batch-id uint)
    (new-location (string-ascii 128))
    (new-custodian principal)
    (temperature int)
    (humidity uint)
    (gps-coordinates (optional (string-ascii 32)))
)
    (match (map-get? supply-chain-tracking batch-id)
        tracking
        (let (
            (current-history (get location-history tracking))
            (new-entry {
                location: new-location,
                custodian: new-custodian,
                timestamp: stacks-block-height,
                temperature: temperature,
                humidity: humidity,
                gps-coordinates: gps-coordinates
            })
        )
            (asserts! (is-eq tx-sender (get current-custodian tracking)) (err err-unauthorized))
            
            ;; Check temperature compliance
            (let ((temp-violation (check-temperature-compliance batch-id temperature)))
                (map-set supply-chain-tracking batch-id (merge tracking {
                    current-custodian: new-custodian,
                    location-history: (unwrap! (as-max-len? (append current-history new-entry) u20) (err err-invalid-verification)),
                    temperature-violations: (if temp-violation (+ (get temperature-violations tracking) u1) (get temperature-violations tracking)),
                    custody-transfers: (+ (get custody-transfers tracking) u1)
                }))
            )
            
            ;; Update batch status and location
            (match (map-get? production-batches batch-id)
                batch
                (map-set production-batches batch-id (merge batch {
                    current-location: new-location,
                    last-updated: stacks-block-height
                }))
                false
            )
            
            (ok true)
        )
        (err err-batch-not-found)
    )
)

(define-public (report-suspicious-activity
    (product-id (optional uint))
    (batch-id (optional uint))
    (activity-type (string-ascii 32))
    (description (string-ascii 256))
    (evidence-hash (string-ascii 64))
    (location (string-ascii 128))
)
    (let (
        (report-id (var-get next-verification-id))
    )
        (map-set suspicious-activity report-id {
            product-id: product-id,
            batch-id: batch-id,
            reporter: tx-sender,
            activity-type: activity-type,
            description: description,
            evidence-hash: evidence-hash,
            location: location,
            reported-at: stacks-block-height,
            investigated: false,
            verified: false
        })
        
        (var-set next-verification-id (+ report-id u1))
        (ok report-id)
    )
)

(define-public (initiate-product-recall
    (product-id uint)
    (recall-reason (string-ascii 256))
)
    (begin
        (asserts! (is-eq tx-sender contract-owner) (err err-unauthorized))
        
        (match (map-get? drug-products product-id)
            product
            (begin
                (map-set drug-products product-id (merge product {recall-status: true}))
                (ok true)
            )
            (err err-product-not-found)
        )
    )
)

;; Private helper functions
(define-private (check-temperature-compliance (batch-id uint) (current-temp int))
    (match (map-get? production-batches batch-id)
        batch
        (let (
            (required-temp (get temperature-requirement batch))
            (tolerance 300) ;; 3C tolerance
        )
            (or 
                (< current-temp (- required-temp tolerance))
                (> current-temp (+ required-temp tolerance))
            )
        )
        false
    )
)

(define-private (generate-unique-identifier (product-id uint) (batch-id uint) (timestamp uint))
    ;; In a real implementation, this would generate a cryptographic hash
    ;; For this demo, we create a simple identifier
    (concat (concat (int-to-ascii product-id) "-") 
           (concat (int-to-ascii batch-id) 
                  (concat "-" (int-to-ascii timestamp))))
)

;; Administrative functions
(define-public (update-authentication-fee (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) (err err-unauthorized))
        (var-set authentication-fee new-fee)
        (ok true)
    )
)

(define-public (deactivate-manufacturer (manufacturer principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) (err err-unauthorized))
        
        (match (map-get? authorized-manufacturers manufacturer)
            manufacturer-data
            (begin
                (map-set authorized-manufacturers manufacturer 
                    (merge manufacturer-data {active: false})
                )
                (ok true)
            )
            (err err-unauthorized-manufacturer)
        )
    )
)

;; title: drug-authentication-system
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

