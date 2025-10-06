// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

/**
 * @title KipuBank
 * @author 
 * @notice Bancito simple donde usuarios depositan ETH en una bóveda personal y pueden retirar hasta un umbral por transacción.
 * @dev Implementa buenas prácticas: errores personalizados, checks-effects-interactions, reentrancy guard simple, y documentación NatSpec.
 */
contract KipuBank {
    /* ------------------------------------------------------------------------
       ERRORS (custom errors to save gas and follow best practices)
       ------------------------------------------------------------------------ */

    /// @notice Revert when amount is zero
    error KipuBank_ZeroAmount();

    /// @notice Revert when a single withdrawal exceeds the allowed per-tx limit
    /// @param requested requested amount
    /// @param limit immutable withdraw limit
    error KipuBank_ExceedsWithdrawLimit(uint256 requested, uint256 limit);

    /// @notice Revert when deposit would exceed the global bank cap
    /// @param attemptedDeposit attempted deposit amount
    /// @param availableSpace remaining capacity in the bank
    error KipuBank_BankCapExceeded(uint256 attemptedDeposit, uint256 availableSpace);

    /// @notice Revert when user tries to withdraw more than their balance
    /// @param requested requested withdrawal
    /// @param balance current user balance
    error KipuBank_InsufficientBalance(uint256 requested, uint256 balance);

    /// @notice Revert when a native transfer fails
    error KipuBank_TransferFailed();

    /// @notice Revert when reentrancy is detected
    error KipuBank_ReentrantCall();

    /* ------------------------------------------------------------------------
       EVENTS
       ------------------------------------------------------------------------ */

    /// @notice Emitted when `who` deposits `amount` and new balance is `newBalance`
    event Deposit(address indexed who, uint256 amount, uint256 newBalance);

    /// @notice Emitted when `who` withdraws `amount` and new balance is `newBalance`
    event Withdraw(address indexed who, uint256 amount, uint256 newBalance);

    /* ------------------------------------------------------------------------
       STATE VARIABLES
       ------------------------------------------------------------------------ */

    /// @notice Mapping from user address to their vault balance (in wei)
    mapping(address => uint256) private _balances;

    /// @notice Límite máximo que se puede retirar por transacción (in wei). Fijado en despliegue.
    uint256 public immutable withdrawLimitPerTx;

    /// @notice Límite global de depósitos para todo el contrato (bank cap, in wei). Fijado en despliegue.
    uint256 public immutable bankCap;

    /// @notice Suma total actualmente almacenada en el contrato (en wei)
    uint256 public totalBankBalance;

    /// @notice Contador total de operaciones de depósito realizadas (incrementa en cada depósito exitoso)
    uint256 public totalDepositCount;

    /// @notice Contador total de operaciones de retiro realizadas (incrementa en cada retiro exitoso)
    uint256 public totalWithdrawCount;

    /// @notice Simple reentrancy guard (0 = not entered, 1 = entered)
    uint8 private _locked;

    /* ------------------------------------------------------------------------
       MODIFIERS
       ------------------------------------------------------------------------ */

    /// @notice Prevents reentrancy on sensitive functions
    modifier nonReentrant() {
        if (_locked == 1) revert KipuBank_ReentrantCall();
        _locked = 1;
        _;
        _locked = 0;
    }

    /// @notice Reverts if amount is zero
    modifier nonZero(uint256 amount) {
        if (amount == 0) revert KipuBank_ZeroAmount();
        _;
    }

    /// @notice Checks that withdrawal amount does not exceed immutable per-tx limit.
    modifier underWithdrawLimit(uint256 amount) {
        if (amount > withdrawLimitPerTx) revert KipuBank_ExceedsWithdrawLimit(amount, withdrawLimitPerTx);
        _;
    }

    /// @notice Checks that deposit will not overflow the bankCap
    modifier withinBankCap(uint256 amount) {
        uint256 available = bankCap - totalBankBalance;
        if (amount > available) revert KipuBank_BankCapExceeded(amount, available);
        _;
    }

    /* ------------------------------------------------------------------------
       CONSTRUCTOR
       ------------------------------------------------------------------------ */

    /**
     * @notice Deploy the KipuBank
     * @param _withdrawLimitPerTx Maximum ETH (wei) that any user may withdraw per transaction
     * @param _bankCap Maximum total ETH (wei) that the bank accepts across all user vaults
     */
    constructor(uint256 _withdrawLimitPerTx, uint256 _bankCap) {
        withdrawLimitPerTx = _withdrawLimitPerTx;
        bankCap = _bankCap;
        _locked = 0;
    }

    /* ------------------------------------------------------------------------
       RECEIVE / FALLBACK
       ------------------------------------------------------------------------ */

    /**
     * @notice Fallback to accept plain ETH transfers into your personal vault.
     *         The same checks as deposit() apply (bank cap).
     * @dev Calls internal _handleDeposit to avoid external call overhead and reentrancy exposure.
     */
    receive() external payable {
        // Use internal deposit handling so receive remains cheap and safe.
        _handleDeposit(msg.sender, msg.value);
    }

    /**
     * @notice Fallback called when calldata is present but doesn't match any function.
     * @dev We choose to revert to prevent accidental ETH loss via fallback with calldata.
     */
    fallback() external payable {
        // If someone sends calldata + ETH to contract, revert to avoid unexpected behavior.
        revert KipuBank_ZeroAmount();
    }

    /* ------------------------------------------------------------------------
       EXTERNAL FUNCTIONS
       ------------------------------------------------------------------------ */

    /**
     * @notice Deposit ETH into the caller's personal vault.
     * @dev Checks: non-zero, within bank cap. Effects: update balances and counters. Interactions: none.
     * @return newBalance The caller's updated balance in wei.
     */
    function deposit() external payable nonZero(msg.value) withinBankCap(msg.value) returns (uint256 newBalance) {
        // Checks are done by modifiers. Now effect:
        _balances[msg.sender] += msg.value;
        totalBankBalance += msg.value;

        // increment counters (use private)
        _incrementDepositCount();

        newBalance = _balances[msg.sender];

        emit Deposit(msg.sender, msg.value, newBalance);
        return newBalance;
    }

    /**
     * @notice Withdraw up to `withdrawLimitPerTx` per transaction from caller's vault.
     * @dev Uses checks-effects-interactions and nonReentrant guard. Emits Withdraw on success.
     * @param amount The amount of wei to withdraw (must be > 0 and <= withdrawLimitPerTx)
     * @return newBalance The caller's remaining balance in wei after withdrawal.
     */
    function withdraw(uint256 amount)
        external
        nonReentrant
        nonZero(amount)
        underWithdrawLimit(amount)
        returns (uint256 newBalance)
    {
        uint256 userBalance = _balances[msg.sender];
        if (amount > userBalance) revert KipuBank_InsufficientBalance(amount, userBalance);

        // --- Effects (reduce balances) ---
        unchecked {
            // safe because we checked amount <= userBalance
            _balances[msg.sender] = userBalance - amount;
        }
        totalBankBalance -= amount;

        // increment counter (private)
        _incrementWithdrawCount();

        // --- Interaction: actual ETH transfer to caller ---
        _safeNativeTransfer(payable(msg.sender), amount);

        newBalance = _balances[msg.sender];
        emit Withdraw(msg.sender, amount, newBalance);
        return newBalance;
    }

    /* ------------------------------------------------------------------------
       VIEW / PUBLIC HELPERS
       ------------------------------------------------------------------------ */

    /**
     * @notice Get the vault balance of an address
     * @param who Address to query
     * @return balance Balance in wei
     */
    function getBalance(address who) external view returns (uint256 balance) {
        return _balances[who];
    }

    /**
     * @notice Convenience view to get caller's vault balance
     * @return balance Caller balance in wei
     */
    function myBalance() external view returns (uint256 balance) {
        return _balances[msg.sender];
    }

    /* ------------------------------------------------------------------------
       PRIVATE / INTERNAL HELPERS
       ------------------------------------------------------------------------ */

    /**
     * @notice Internal handler used by `receive()` to process simple transfers.
     * @dev This function is private to follow the requirement of having at least one private function.
     *      It applies the same checks/effects as deposit(). It is `private` intentionally.
     * @param from The sender of the ETH (usually msg.sender)
     * @param amount The amount sent (in wei)
     */
    function _handleDeposit(address from, uint256 amount) private nonZero(amount) withinBankCap(amount) {
        // Effects
        _balances[from] += amount;
        totalBankBalance += amount;

        _incrementDepositCount();

        emit Deposit(from, amount, _balances[from]);
    }

    /**
     * @notice Internal safe native transfer helper that uses call and checks success.
     * @dev Marked `private` to follow the requirement. Uses low-level call pattern for native transfers.
     *      This is the single place performing external ETH send to an address.
     * @param to Recipient address payable
     * @param amount Wei amount to send
     */
    function _safeNativeTransfer(address payable to, uint256 amount) private {
        (bool ok, ) = to.call{value: amount}("");
        if (!ok) revert KipuBank_TransferFailed();
    }

    /**
     * @notice Increment deposit counter (internal helper)
     * @dev small private helper to keep effects tidy and modular.
     */
    function _incrementDepositCount() private {
        unchecked {
            totalDepositCount += 1;
        }
    }

    /**
     * @notice Increment withdraw counter (internal helper)
     */
    function _incrementWithdrawCount() private {
        unchecked {
            totalWithdrawCount += 1;
        }
    }

    /* ------------------------------------------------------------------------
       ADMIN / UTILITY (optional read-only helpers)
       ------------------------------------------------------------------------ */

    /**
     * @notice Returns both the contract's reported totalBankBalance and the contract's actual ETH balance.
     * @dev Useful to sanity check accounting.
     * @return reported totalBankBalance (sum of user balances), actualBalance actual ETH held by contract (address(this).balance)
     */
    function bankAccounting() external view returns (uint256 reported, uint256 actualBalance) {
        reported = totalBankBalance;
        actualBalance = address(this).balance;
    }
}