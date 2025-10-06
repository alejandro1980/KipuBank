# 🏦 KipuBank

KipuBank es un contrato inteligente escrito en Solidity que simula un pequeño banco descentralizado donde cada usuario puede depositar y retirar ETH (tokens nativos de la red).  
La idea principal fue implementar buenas prácticas de seguridad y organización del código, usando variables `immutable`, errores personalizados y eventos para registrar todas las operaciones importantes.

---

## 💡 Descripción general

El contrato permite que los usuarios depositen ETH en una bóveda personal y también retiren fondos, pero con dos restricciones:
1. Cada retiro tiene un **límite máximo fijo** (`withdrawLimit`).
2. Existe un **tope global de depósitos** (`bankCap`) definido al momento del despliegue.

También lleva registro de la cantidad total de depósitos y retiros que se realizan en todo el sistema.  
Cada operación válida emite un evento para facilitar la trazabilidad en la blockchain.

---

## ⚙️ Variables principales

Dentro del contrato se declararon distintas variables con responsabilidades claras:

- `withdrawLimit`: es `immutable`, se define solo una vez en el constructor y marca el máximo que puede retirarse por transacción.  
- `bankCap`: también es `immutable` y representa el límite global de fondos que puede aceptar el contrato.  
- `balances`: es un `mapping` que guarda el saldo de cada dirección que deposita fondos.  
- `totalDeposited` y `totalWithdrawn`: almacenan la cantidad total de ETH depositados y retirados por todos los usuarios.

---

## 🧱 Estructura y seguridad

Para reforzar la seguridad se siguieron varias buenas prácticas:
- Se usaron **errores personalizados** (`error`) en lugar de mensajes de texto, lo cual ahorra gas y hace más legible el código.  
- Se aplicó el patrón **checks-effects-interactions**, primero validando las condiciones y actualizando el estado antes de realizar la transferencia.  
- Se creó un **modifier** para validar montos y evitar duplicar lógica.  
- Las transferencias de ETH se hacen con `call`, controlando el resultado para evitar reentradas.  

---

## 🔧 Funciones principales

### `constructor(uint256 bankCap_, uint256 withdrawLimit_)`
Se ejecuta una sola vez al desplegar el contrato.  
Guarda los valores del tope global y del límite de retiro. Ambos quedan como `immutable`.

### `deposit() external payable`
Permite que cualquier usuario deposite ETH en el contrato.  
Actualiza su balance, incrementa el total global de depósitos y emite un evento `Deposit`.

### `withdraw(uint256 amount) external`
Permite retirar fondos siempre que:
- El monto no supere el saldo del usuario.
- El monto no exceda el `withdrawLimit`.

Actualiza los contadores y usa una llamada segura (`call`) para enviar el ETH.  
Emite el evento `Withdraw`.

### `getBalance() external view returns (uint256)`
Devuelve el saldo disponible del usuario que llama la función.  
Es una función de solo lectura y no consume gas.

### `_updateDepositStats(address user, uint256 amount) private`
Función privada utilizada internamente para actualizar estadísticas de depósitos.  
Ayuda a mantener el código ordenado y reutilizable.

---

## 🧩 Eventos

El contrato emite dos eventos que permiten rastrear fácilmente la actividad desde fuera:

```solidity
event Deposit(address indexed user, uint256 amount);
event Withdraw(address indexed user, uint256 amount);