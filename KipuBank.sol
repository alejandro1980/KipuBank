// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;
/**
 * @title KipuBank
 * @dev Versión mejorada del contrato original. Incluye:
 *  - Control de acceso con roles (admin)
 *  - Soporte multi-token (ETH + ERC20)
 *  - Contabilidad interna multi-activo
 *  - Límite total del banco (bank cap) basado en USD usando Chainlink
 *  - Eventos y errores personalizados
 *  - Buenas prácticas de seguridad (checks-effects-interactions)
 */
import "@openzeppelin/contracts/utils/Address.sol";
import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import "@chainlink/contracts/src/v0.8/interfaces/AggregatorV3Interface.sol";

contract KipuBank is AccessControl {
    using Address for address payable;

    /// ------------------------------
    /// 🔐 Roles y constantes
    /// ------------------------------
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");

    uint256 public immutable withdrawLimitPerTx; // Límite por transacción en USD (escala 1e18)
    uint256 public immutable bankCapUsd;         // Cap total del banco en USD (escala 1e18)
    AggregatorV3Interface public immutable ethUsdPriceFeed;

    /// ------------------------------
    /// 💰 Contabilidad interna
    /// ------------------------------
    // token => usuario => balance
    mapping(address => mapping(address => uint256)) private balances;

    // Total en USD (suma de todos los depósitos convertidos)
    uint256 public totalBankUsd;

    /// Dirección especial para Ether
    address public constant NATIVE_TOKEN = address(0);

    /// ------------------------------
    /// ⚙️ Eventos
    /// ------------------------------
    event Deposit(address indexed user, address indexed token, uint256 amount, uint256 amountUsd);
    event Withdraw(address indexed user, address indexed token, uint256 amount, uint256 amountUsd);
    event TokenRegistered(address indexed token);

    /// ------------------------------
    /// 🚨 Errores personalizados
    /// ------------------------------
    error ExceedsWithdrawLimit();
    error ExceedsBankCap();
    error InsufficientBalance();
    error TransferFailed();
    error InvalidAmount();

    /// ------------------------------
    /// 🏗️ Constructor
    /// ------------------------------
    constructor(
        uint256 _withdrawLimitPerTxUsd,
        uint256 _bankCapUsd,
        address _priceFeed
    ) {
        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(ADMIN_ROLE, msg.sender);

        withdrawLimitPerTx = _withdrawLimitPerTxUsd;
        bankCapUsd = _bankCapUsd;
        ethUsdPriceFeed = AggregatorV3Interface(_priceFeed);
    }

    /// ------------------------------
    /// 📥 Depósitos
    /// ------------------------------

    /**
     * @dev Depósito en ETH
     */
    function depositEther() external payable {
        if (msg.value == 0) revert InvalidAmount();

        uint256 amountUsd = _convertEthToUsd(msg.value);
        uint256 newTotal = totalBankUsd + amountUsd;

        if (newTotal > bankCapUsd) revert ExceedsBankCap();

        totalBankUsd = newTotal;
        balances[NATIVE_TOKEN][msg.sender] += msg.value;

        emit Deposit(msg.sender, NATIVE_TOKEN, msg.value, amountUsd);
    }

    /**
     * @dev Depósito de tokens ERC20
     */
    function depositToken(address token, uint256 amount) external {
        if (amount == 0) revert InvalidAmount();

        IERC20(token).transferFrom(msg.sender, address(this), amount);

        // Convertimos el token a USD usando su cantidad y decimales
        uint256 amountUsd = _convertTokenToUsd(token, amount);

        uint256 newTotal = totalBankUsd + amountUsd;
        if (newTotal > bankCapUsd) revert ExceedsBankCap();

        totalBankUsd = newTotal;
        balances[token][msg.sender] += amount;

        emit Deposit(msg.sender, token, amount, amountUsd);
    }

    /// ------------------------------
    /// 📤 Retiros
    /// ------------------------------
    function withdrawEther(uint256 amount) external {
        if (amount == 0) revert InvalidAmount();
        if (balances[NATIVE_TOKEN][msg.sender] < amount) revert InsufficientBalance();

        uint256 amountUsd = _convertEthToUsd(amount);
        if (amountUsd > withdrawLimitPerTx) revert ExceedsWithdrawLimit();

        balances[NATIVE_TOKEN][msg.sender] -= amount;
        totalBankUsd -= amountUsd;

        (bool success, ) = msg.sender.call{value: amount}("");
        if (!success) revert TransferFailed();

        emit Withdraw(msg.sender, NATIVE_TOKEN, amount, amountUsd);
    }

    function withdrawToken(address token, uint256 amount) external {
        if (amount == 0) revert InvalidAmount();
        if (balances[token][msg.sender] < amount) revert InsufficientBalance();

        uint256 amountUsd = _convertTokenToUsd(token, amount);
        if (amountUsd > withdrawLimitPerTx) revert ExceedsWithdrawLimit();

        balances[token][msg.sender] -= amount;
        totalBankUsd -= amountUsd;

        if (!IERC20(token).transfer(msg.sender, amount)) revert TransferFailed();

        emit Withdraw(msg.sender, token, amount, amountUsd);
    }

    /// ------------------------------
    /// 🔍 Funciones de vista
    /// ------------------------------
    function getBalance(address token, address user) external view returns (uint256) {
        return balances[token][user];
    }

    function getEthPrice() public view returns (uint256) {
        (, int256 price,,,) = ethUsdPriceFeed.latestRoundData();
        return uint256(price) * 1e10; // Chainlink devuelve 8 decimales
    }

    /// ------------------------------
    /// 🔧 Funciones internas
    /// ------------------------------

    function _convertEthToUsd(uint256 ethAmount) internal view returns (uint256) {
        uint256 ethPrice = getEthPrice(); // 1 ETH en USD (1e18)
        return (ethAmount * ethPrice) / 1e18;
    }

    function _convertTokenToUsd(address token, uint256 amount) internal view returns (uint256) {
        uint8 decimals = IERC20Metadata(token).decimals();
        uint256 amountNormalized = (amount * 1e18) / (10 ** decimals);
        // Suponemos que el token sigue el precio 1:1 con USD (por simplicidad)
        return amountNormalized;
    }
}