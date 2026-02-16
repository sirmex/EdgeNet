;; title: EdgeNet
;; version: 1.0.0
;; summary: Edge computing and 5G infrastructure buildout synthetic asset instrument
;; description: This contract manages synthetic assets representing shares in edge computing
;;              and 5G infrastructure. Users can mint assets, trade them, and track infrastructure metrics.

;; traits
;;

;; token definitions
(define-fungible-token edge-token)

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-invalid-amount (err u102))
(define-constant err-insufficient-balance (err u103))
(define-constant err-infrastructure-not-found (err u104))
(define-constant err-already-exists (err u105))
(define-constant err-invalid-price (err u106))
(define-constant err-transfer-failed (err u107))

;; Token configuration
(define-constant token-decimals u6)
(define-constant initial-supply u1000000000000) ;; 1 million tokens with 6 decimals

;; data vars
(define-data-var total-infrastructure-nodes uint u0)
(define-data-var total-5g-towers uint u0)
(define-data-var token-price-usd uint u1000000) ;; Price in micro-USD (1 USD = 1,000,000)
(define-data-var is-paused bool false)
(define-data-var total-value-locked uint u0)

;; data maps
;; Track infrastructure nodes
(define-map infrastructure-nodes
    { node-id: uint }
    {
        location: (string-ascii 100),
        compute-capacity: uint,
        network-bandwidth: uint,
        is-active: bool,
        operator: principal,
        deployment-date: uint
    }
)

;; Track 5G towers
(define-map tower-infrastructure
    { tower-id: uint }
    {
        location: (string-ascii 100),
        coverage-radius: uint,
        frequency-band: (string-ascii 20),
        is-operational: bool,
        operator: principal,
        installation-date: uint
    }
)

;; User stakes in infrastructure
(define-map user-stakes
    { user: principal }
    {
        total-staked: uint,
        nodes-contributed: uint,
        towers-contributed: uint,
        last-claim-date: uint
    }
)

;; Asset holders
(define-map asset-balances
    { holder: principal }
    { balance: uint }
)

;; Approved operators
(define-map approved-operators
    { operator: principal }
    { is-approved: bool }
)

;; public functions

;; Initialize the contract (mint initial supply to contract owner)
(define-public (initialize)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (try! (ft-mint? edge-token initial-supply contract-owner))
        (ok true)
    )
)

;; Register a new edge computing node
(define-public (register-node (node-id uint) (location (string-ascii 100))
                               (compute-capacity uint) (network-bandwidth uint))
    (let
        (
            (caller tx-sender)
        )
        (asserts! (not (get-paused)) err-not-authorized)
        (asserts! (is-none (map-get? infrastructure-nodes { node-id: node-id })) err-already-exists)

        (map-set infrastructure-nodes
            { node-id: node-id }
            {
                location: location,
                compute-capacity: compute-capacity,
                network-bandwidth: network-bandwidth,
                is-active: true,
                operator: caller,
                deployment-date: stacks-block-height
            }
        )

        (var-set total-infrastructure-nodes (+ (var-get total-infrastructure-nodes) u1))
        (update-user-stake caller u1 u0)
        (ok node-id)
    )
)

;; Register a new 5G tower
(define-public (register-tower (tower-id uint) (location (string-ascii 100))
                                (coverage-radius uint) (frequency-band (string-ascii 20)))
    (let
        (
            (caller tx-sender)
        )
        (asserts! (not (get-paused)) err-not-authorized)
        (asserts! (is-none (map-get? tower-infrastructure { tower-id: tower-id })) err-already-exists)

        (map-set tower-infrastructure
            { tower-id: tower-id }
            {
                location: location,
                coverage-radius: coverage-radius,
                frequency-band: frequency-band,
                is-operational: true,
                operator: caller,
                installation-date: stacks-block-height
            }
        )

        (var-set total-5g-towers (+ (var-get total-5g-towers) u1))
        (update-user-stake caller u0 u1)
        (ok tower-id)
    )
)

;; Mint synthetic assets based on infrastructure contribution
(define-public (mint-assets (amount uint))
    (let
        (
            (recipient tx-sender)
        )
        (asserts! (not (get-paused)) err-not-authorized)
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)

        (try! (ft-mint? edge-token amount recipient))
        (ok true)
    )
)

;; Transfer assets between users
(define-public (transfer (amount uint) (sender principal) (recipient principal) (memo (optional (buff 34))))
    (begin
        (asserts! (not (get-paused)) err-not-authorized)
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (is-eq tx-sender sender) err-not-authorized)

        (try! (ft-transfer? edge-token amount sender recipient))
        (ok true)
    )
)

;; Stake tokens to earn rewards
(define-public (stake-tokens (amount uint))
    (let
        (
            (caller tx-sender)
            (current-stake (get-user-total-stake caller))
        )
        (asserts! (not (get-paused)) err-not-authorized)
        (asserts! (> amount u0) err-invalid-amount)

        ;; Transfer tokens from user to contract
        (try! (ft-transfer? edge-token amount caller (as-contract tx-sender)))

        ;; Update user stake
        (map-set user-stakes
            { user: caller }
            (merge (get-user-stake-info caller)
                {
                    total-staked: (+ current-stake amount),
                    last-claim-date: stacks-block-height
                }
            )
        )

        (var-set total-value-locked (+ (var-get total-value-locked) amount))
        (ok amount)
    )
)

;; Unstake tokens
(define-public (unstake-tokens (amount uint))
    (let
        (
            (caller tx-sender)
            (current-stake (get-user-total-stake caller))
        )
        (asserts! (not (get-paused)) err-not-authorized)
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (>= current-stake amount) err-insufficient-balance)

        ;; Transfer tokens from contract to user
        (try! (as-contract (ft-transfer? edge-token amount tx-sender caller)))

        ;; Update user stake
        (map-set user-stakes
            { user: caller }
            (merge (get-user-stake-info caller)
                { total-staked: (- current-stake amount) }
            )
        )

        (var-set total-value-locked (- (var-get total-value-locked) amount))
        (ok amount)
    )
)

;; Update token price (owner only)
(define-public (update-token-price (new-price uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (> new-price u0) err-invalid-price)
        (var-set token-price-usd new-price)
        (ok true)
    )
)

;; Pause/unpause contract (owner only)
(define-public (set-paused (paused bool))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set is-paused paused)
        (ok true)
    )
)

;; Approve operator
(define-public (approve-operator (operator principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-set approved-operators { operator: operator } { is-approved: true })
        (ok true)
    )
)

;; Revoke operator
(define-public (revoke-operator (operator principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-set approved-operators { operator: operator } { is-approved: false })
        (ok true)
    )
)

;; Deactivate node (operator only)
(define-public (deactivate-node (node-id uint))
    (let
        (
            (node (unwrap! (map-get? infrastructure-nodes { node-id: node-id }) err-infrastructure-not-found))
        )
        (asserts! (is-eq tx-sender (get operator node)) err-not-authorized)

        (map-set infrastructure-nodes
            { node-id: node-id }
            (merge node { is-active: false })
        )
        (ok true)
    )
)

;; Deactivate tower (operator only)
(define-public (deactivate-tower (tower-id uint))
    (let
        (
            (tower (unwrap! (map-get? tower-infrastructure { tower-id: tower-id }) err-infrastructure-not-found))
        )
        (asserts! (is-eq tx-sender (get operator tower)) err-not-authorized)

        (map-set tower-infrastructure
            { tower-id: tower-id }
            (merge tower { is-operational: false })
        )
        (ok true)
    )
)

;; read only functions

;; Get token balance
(define-read-only (get-balance (account principal))
    (ok (ft-get-balance edge-token account))
)

;; Get total supply
(define-read-only (get-total-supply)
    (ok (ft-get-supply edge-token))
)

;; Get token name
(define-read-only (get-name)
    (ok "EdgeNet Token")
)

;; Get token symbol
(define-read-only (get-symbol)
    (ok "EDGE")
)

;; Get token decimals
(define-read-only (get-decimals)
    (ok token-decimals)
)

;; Get token URI
(define-read-only (get-token-uri)
    (ok (some "https://edgenet.io/token-metadata.json"))
)

;; Get current token price
(define-read-only (get-token-price)
    (ok (var-get token-price-usd))
)

;; Get total infrastructure nodes
(define-read-only (get-total-nodes)
    (ok (var-get total-infrastructure-nodes))
)

;; Get total 5G towers
(define-read-only (get-total-towers)
    (ok (var-get total-5g-towers))
)

;; Get node information
(define-read-only (get-node-info (node-id uint))
    (ok (map-get? infrastructure-nodes { node-id: node-id }))
)

;; Get tower information
(define-read-only (get-tower-info (tower-id uint))
    (ok (map-get? tower-infrastructure { tower-id: tower-id }))
)

;; Get user stake information
(define-read-only (get-user-stake (user principal))
    (ok (map-get? user-stakes { user: user }))
)

;; Get total value locked
(define-read-only (get-total-value-locked)
    (ok (var-get total-value-locked))
)

;; Check if contract is paused
(define-read-only (get-paused)
    (var-get is-paused)
)

;; Check if operator is approved
(define-read-only (is-approved-operator (operator principal))
    (default-to false (get is-approved (map-get? approved-operators { operator: operator })))
)

;; Get infrastructure metrics
(define-read-only (get-infrastructure-metrics)
    (ok {
        total-nodes: (var-get total-infrastructure-nodes),
        total-towers: (var-get total-5g-towers),
        total-value-locked: (var-get total-value-locked),
        token-price: (var-get token-price-usd)
    })
)

;; private functions

;; Update user stake
(define-private (update-user-stake (user principal) (nodes-delta uint) (towers-delta uint))
    (let
        (
            (current-stake (get-user-stake-info user))
        )
        (map-set user-stakes
            { user: user }
            {
                total-staked: (get total-staked current-stake),
                nodes-contributed: (+ (get nodes-contributed current-stake) nodes-delta),
                towers-contributed: (+ (get towers-contributed current-stake) towers-delta),
                last-claim-date: (get last-claim-date current-stake)
            }
        )
        true
    )
)

;; Get user stake info (with defaults)
(define-private (get-user-stake-info (user principal))
    (default-to
        { total-staked: u0, nodes-contributed: u0, towers-contributed: u0, last-claim-date: u0 }
        (map-get? user-stakes { user: user })
    )
)

;; Get user total stake
(define-private (get-user-total-stake (user principal))
    (get total-staked (get-user-stake-info user))
)
