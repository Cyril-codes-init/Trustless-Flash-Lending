;; Flash Loan Liquidity Protocol
;; Decentralized lending platform enabling instant, uncollateralized loans with atomic repayment.
;; Liquidity providers earn protocol fees by depositing STX into a shared pool that borrowers
;; access through trustless flash loans requiring same-transaction repayment with interest.

(define-constant contract-owner tx-sender)
(define-constant contract-principal (as-contract tx-sender))

(define-constant ERR-UNAUTHORIZED-ACCESS (err u200))
(define-constant ERR-INSUFFICIENT-POOL-LIQUIDITY (err u201))
(define-constant ERR-LOAN-REPAYMENT-FAILED (err u202))
(define-constant ERR-INVALID-LOAN-AMOUNT (err u203))
(define-constant ERR-NO-PROVIDER-LIQUIDITY (err u204))
(define-constant ERR-INSUFFICIENT-SHARE-BALANCE (err u205))
(define-constant ERR-REENTRANCY-DETECTED (err u206))
(define-constant ERR-RECIPIENT-CALLBACK-FAILED (err u207))
(define-constant ERR-INVALID-RECIPIENT-CONTRACT (err u208))
(define-constant ERR-PROTOCOL-PAUSED (err u209))
(define-constant ERR-INVALID-FEE-CALCULATION (err u210))
(define-constant ERR-ZERO-SHARES-CALCULATED (err u211))
(define-constant ERR-BELOW-MINIMUM-DEPOSIT (err u212))
(define-constant ERR-SLIPPAGE-TOLERANCE-EXCEEDED (err u213))
(define-constant ERR-INVALID-TRAIT-IMPLEMENTATION (err u214))

(define-constant loan-fee-rate-bps u30)
(define-constant fee-denominator u10000)
(define-constant min-deposit-threshold u1000)
(define-constant max-loan-size u100000000000)
(define-constant share-precision-multiplier u1000000)

(define-data-var pool-total-balance uint u0)
(define-data-var shares-supply-total uint u0)
(define-data-var fees-pool-undistributed uint u0)
(define-data-var reentrancy-guard-active bool false)
(define-data-var protocol-is-paused bool false)
(define-data-var lifetime-loans-count uint u0)
(define-data-var lifetime-volume-total uint u0)

(define-map liquidity-provider-positions
  { provider: principal }
  { 
    shares-owned: uint,
    first-deposit-height: uint
  }
)

(define-map borrower-activity-records
  { borrower: principal }
  {
    loans-received-count: uint,
    total-amount-borrowed: uint,
    total-fees-paid: uint
  }
)

(define-map fee-claims-history
  { provider: principal }
  { cumulative-fees-claimed: uint }
)

(define-trait flash-loan-recipient-trait
  (
    (execute-flash-loan (uint principal) (response bool uint))
  )
)

(define-private (calculate-fee-amount (principal-amount uint))
  (/ (* principal-amount loan-fee-rate-bps) fee-denominator)
)

(define-private (calculate-shares-to-mint (deposit-stx-amount uint))
  (let
    (
      (pool-balance (var-get pool-total-balance))
      (existing-shares (var-get shares-supply-total))
    )
    (if (is-eq existing-shares u0)
      (* deposit-stx-amount share-precision-multiplier)
      (/ (* deposit-stx-amount existing-shares) pool-balance)
    )
  )
)

(define-private (calculate-stx-from-shares (share-amount uint))
  (let
    (
      (pool-balance (var-get pool-total-balance))
      (existing-shares (var-get shares-supply-total))
    )
    (if (is-eq existing-shares u0)
      u0
      (/ (* share-amount pool-balance) existing-shares)
    )
  )
)

(define-private (calculate-provider-fee-share (provider-principal principal))
  (let
    (
      (provider-shares (default-to u0 (get shares-owned (map-get? liquidity-provider-positions { provider: provider-principal }))))
      (total-shares (var-get shares-supply-total))
      (available-fees (var-get fees-pool-undistributed))
    )
    (if (is-eq total-shares u0)
      u0
      (/ (* provider-shares available-fees) total-shares)
    )
  )
)

(define-private (update-borrower-stats (borrower-principal principal) (loan-principal uint) (fee-paid uint))
  (let
    (
      (current-stats (default-to 
        { loans-received-count: u0, total-amount-borrowed: u0, total-fees-paid: u0 }
        (map-get? borrower-activity-records { borrower: borrower-principal })
      ))
    )
    (map-set borrower-activity-records
      { borrower: borrower-principal }
      {
        loans-received-count: (+ (get loans-received-count current-stats) u1),
        total-amount-borrowed: (+ (get total-amount-borrowed current-stats) loan-principal),
        total-fees-paid: (+ (get total-fees-paid current-stats) fee-paid)
      }
    )
  )
)

(define-public (add-liquidity (stx-amount uint))
  (let
    (
      (shares-to-mint (calculate-shares-to-mint stx-amount))
      (existing-position (map-get? liquidity-provider-positions { provider: tx-sender }))
    )
    (asserts! (not (var-get protocol-is-paused)) ERR-PROTOCOL-PAUSED)
    (asserts! (> stx-amount u0) ERR-INVALID-LOAN-AMOUNT)
    (asserts! (>= stx-amount min-deposit-threshold) ERR-BELOW-MINIMUM-DEPOSIT)
    (asserts! (> shares-to-mint u0) ERR-ZERO-SHARES-CALCULATED)
    
    (try! (stx-transfer? stx-amount tx-sender contract-principal))
    
    (match existing-position
      position-data
        (map-set liquidity-provider-positions
          { provider: tx-sender }
          {
            shares-owned: (+ (get shares-owned position-data) shares-to-mint),
            first-deposit-height: (get first-deposit-height position-data)
          }
        )
      (map-set liquidity-provider-positions
        { provider: tx-sender }
        {
          shares-owned: shares-to-mint,
          first-deposit-height: stacks-block-height
        }
      )
    )
    
    (var-set pool-total-balance (+ (var-get pool-total-balance) stx-amount))
    (var-set shares-supply-total (+ (var-get shares-supply-total) shares-to-mint))
    
    (print {
      action: "liquidity-added",
      provider: tx-sender,
      stx-deposited: stx-amount,
      shares-minted: shares-to-mint,
      pool-balance: (var-get pool-total-balance),
      height: stacks-block-height
    })
    
    (ok shares-to-mint)
  )
)

(define-public (remove-liquidity (shares-to-burn uint) (min-stx-out uint))
  (let
    (
      (position-data (unwrap! (map-get? liquidity-provider-positions { provider: tx-sender }) ERR-NO-PROVIDER-LIQUIDITY))
      (shares-balance (get shares-owned position-data))
      (stx-to-return (calculate-stx-from-shares shares-to-burn))
      (earned-fees (calculate-provider-fee-share tx-sender))
      (total-payout (+ stx-to-return earned-fees))
    )
    (asserts! (not (var-get protocol-is-paused)) ERR-PROTOCOL-PAUSED)
    (asserts! (> shares-to-burn u0) ERR-INVALID-LOAN-AMOUNT)
    (asserts! (<= shares-to-burn shares-balance) ERR-INSUFFICIENT-SHARE-BALANCE)
    (asserts! (> stx-to-return u0) ERR-INVALID-LOAN-AMOUNT)
    (asserts! (>= stx-to-return min-stx-out) ERR-SLIPPAGE-TOLERANCE-EXCEEDED)
    (asserts! (>= (var-get pool-total-balance) stx-to-return) ERR-INSUFFICIENT-POOL-LIQUIDITY)
    
    (if (is-eq shares-to-burn shares-balance)
      (map-delete liquidity-provider-positions { provider: tx-sender })
      (map-set liquidity-provider-positions
        { provider: tx-sender }
        (merge position-data { shares-owned: (- shares-balance shares-to-burn) })
      )
    )
    
    (var-set shares-supply-total (- (var-get shares-supply-total) shares-to-burn))
    (var-set pool-total-balance (- (var-get pool-total-balance) stx-to-return))
    
    (if (> earned-fees u0)
      (var-set fees-pool-undistributed (- (var-get fees-pool-undistributed) earned-fees))
      false
    )
    
    (try! (as-contract (stx-transfer? total-payout tx-sender tx-sender)))
    
    (print {
      action: "liquidity-removed",
      provider: tx-sender,
      shares-burned: shares-to-burn,
      stx-returned: stx-to-return,
      fees-paid: earned-fees,
      total-received: total-payout,
      height: stacks-block-height
    })
    
    (ok total-payout)
  )
)

(define-public (execute-flash-loan 
                 (borrow-amount uint) 
                 (recipient-contract <flash-loan-recipient-trait>))
  (let
    (
      (fee-amount (calculate-fee-amount borrow-amount))
      (repayment-required (+ borrow-amount fee-amount))
      (recipient-address (contract-of recipient-contract))
      (balance-before-loan (var-get pool-total-balance))
    )
    (asserts! (not (var-get protocol-is-paused)) ERR-PROTOCOL-PAUSED)
    (asserts! (not (var-get reentrancy-guard-active)) ERR-REENTRANCY-DETECTED)
    (asserts! (> borrow-amount u0) ERR-INVALID-LOAN-AMOUNT)
    (asserts! (<= borrow-amount max-loan-size) ERR-INVALID-LOAN-AMOUNT)
    (asserts! (>= balance-before-loan borrow-amount) ERR-INSUFFICIENT-POOL-LIQUIDITY)
    (asserts! (not (is-eq recipient-address contract-principal)) ERR-INVALID-RECIPIENT-CONTRACT)
    
    (var-set reentrancy-guard-active true)
    
    (var-set pool-total-balance (- balance-before-loan borrow-amount))
    
    (try! (as-contract (stx-transfer? borrow-amount tx-sender recipient-address)))
    
    (let
      (
        (execution-success (unwrap! (contract-call? recipient-contract execute-flash-loan borrow-amount contract-principal) 
          (begin
            (var-set reentrancy-guard-active false)
            ERR-RECIPIENT-CALLBACK-FAILED
          )
        ))
      )
      (asserts! execution-success 
        (begin
          (var-set reentrancy-guard-active false)
          ERR-RECIPIENT-CALLBACK-FAILED
        )
      )
    )
    
    (let
      (
        (balance-after-execution (stx-get-balance contract-principal))
        (required-final-balance (+ balance-before-loan fee-amount))
      )
      (asserts! (>= balance-after-execution required-final-balance) ERR-LOAN-REPAYMENT-FAILED)
      
      (var-set pool-total-balance balance-after-execution)
      (var-set fees-pool-undistributed (+ (var-get fees-pool-undistributed) fee-amount))
      (var-set lifetime-loans-count (+ (var-get lifetime-loans-count) u1))
      (var-set lifetime-volume-total (+ (var-get lifetime-volume-total) borrow-amount))
      
      (update-borrower-stats tx-sender borrow-amount fee-amount)
      
      (var-set reentrancy-guard-active false)
      
      (print {
        action: "flash-loan-completed",
        borrower: tx-sender,
        recipient: recipient-address,
        principal: borrow-amount,
        fee: fee-amount,
        repaid: repayment-required,
        height: stacks-block-height
      })
      
      (ok { loan-amount: borrow-amount, fee-amount: fee-amount })
    )
  )
)

(define-public (withdraw-earned-fees)
  (let
    (
      (fees-available (calculate-provider-fee-share tx-sender))
      (position-exists (unwrap! (map-get? liquidity-provider-positions { provider: tx-sender }) ERR-NO-PROVIDER-LIQUIDITY))
    )
    (asserts! (> fees-available u0) ERR-INVALID-LOAN-AMOUNT)
    (asserts! (>= (var-get fees-pool-undistributed) fees-available) ERR-INSUFFICIENT-POOL-LIQUIDITY)
    
    (var-set fees-pool-undistributed (- (var-get fees-pool-undistributed) fees-available))
    
    (try! (as-contract (stx-transfer? fees-available tx-sender tx-sender)))
    
    (let
      (
        (historical-claims (default-to u0 (get cumulative-fees-claimed (map-get? fee-claims-history { provider: tx-sender }))))
      )
      (map-set fee-claims-history
        { provider: tx-sender }
        { cumulative-fees-claimed: (+ historical-claims fees-available) }
      )
    )
    
    (print {
      action: "fees-withdrawn",
      provider: tx-sender,
      amount: fees-available,
      height: stacks-block-height
    })
    
    (ok fees-available)
  )
)

(define-read-only (get-pool-status)
  {
    liquidity-available: (var-get pool-total-balance),
    shares-outstanding: (var-get shares-supply-total),
    fees-pending-distribution: (var-get fees-pool-undistributed),
    paused: (var-get protocol-is-paused),
    loans-executed: (var-get lifetime-loans-count),
    volume-all-time: (var-get lifetime-volume-total)
  }
)

(define-read-only (get-provider-info (provider-principal principal))
  (match (map-get? liquidity-provider-positions { provider: provider-principal })
    position
      (let
        (
          (stx-value (calculate-stx-from-shares (get shares-owned position)))
          (fees-earned (calculate-provider-fee-share provider-principal))
        )
        (some {
          shares-balance: (get shares-owned position),
          stx-equivalent: stx-value,
          unclaimed-fees: fees-earned,
          total-value: (+ stx-value fees-earned),
          joined-at-height: (get first-deposit-height position)
        })
      )
    none
  )
)

(define-read-only (get-borrower-info (borrower-principal principal))
  (map-get? borrower-activity-records { borrower: borrower-principal })
)

(define-read-only (estimate-loan-cost (amount uint))
  (let
    (
      (fee (calculate-fee-amount amount))
    )
    {
      loan-principal: amount,
      fee-charged: fee,
      total-due: (+ amount fee),
      rate-bps: loan-fee-rate-bps
    }
  )
)

(define-read-only (convert-shares-to-stx (share-count uint))
  (let
    (
      (stx-equivalent (calculate-stx-from-shares share-count))
    )
    {
      shares-input: share-count,
      stx-value: stx-equivalent,
      price-per-share: (if (> share-count u0)
        (/ (* stx-equivalent share-precision-multiplier) share-count)
        u0
      )
    }
  )
)

(define-read-only (check-protocol-health)
  (and 
    (not (var-get protocol-is-paused))
    (not (var-get reentrancy-guard-active))
    (> (var-get pool-total-balance) u0)
  )
)

(define-read-only (get-borrowing-capacity)
  (let
    (
      (available-liquidity (var-get pool-total-balance))
      (maximum-allowed (if (< available-liquidity max-loan-size)
        available-liquidity
        max-loan-size
      ))
    )
    {
      pool-liquidity: available-liquidity,
      max-per-loan: max-loan-size,
      current-max-borrow: maximum-allowed
    }
  )
)

(define-public (pause-all-operations)
  (begin
    (asserts! (is-eq tx-sender contract-owner) ERR-UNAUTHORIZED-ACCESS)
    (var-set protocol-is-paused true)
    (print { action: "protocol-paused", height: stacks-block-height })
    (ok true)
  )
)

(define-public (unpause-all-operations)
  (begin
    (asserts! (is-eq tx-sender contract-owner) ERR-UNAUTHORIZED-ACCESS)
    (var-set protocol-is-paused false)
    (print { action: "protocol-unpaused", height: stacks-block-height })
    (ok true)
  )
)

(define-read-only (get-protocol-parameters)
  {
    fee-rate-bps: loan-fee-rate-bps,
    min-deposit: min-deposit-threshold,
    max-loan: max-loan-size,
    share-multiplier: share-precision-multiplier,
    owner: contract-owner
  }
)