# Fake News Detector dApp (Hardhat 3 + Viem + Ignition)

A minimal, local-only dApp showing **time-boxed paid voting** on news submissions. Voters pay a fixed fee per vote; after the window ends, the contract finalizes the verdict and **majority voters can claim rewards** (pull-payment, gas-safe).  
> **Scope:** This README covers the on-chain + CLI workflow only (no UI).

---

## ✨ Features

- **Hardhat 3** project using **@nomicfoundation/hardhat-toolbox-viem**
- **Ignition** declarative deployment with parameters file
- **Time-limited voting** (global `votingDuration` in seconds)
- **Paid votes** with a fixed `voteFeeWei`
- **Finalization** after the window ends
- **Reward distribution**: equal split of the pool to the **majority** voters (pull-claim)
- **Safety**: checks-effects-interactions order + simple `nonReentrant` guard

---

## 🧱 Contract Summary

`contracts/FakeNewsRegistry.sol` (Solidity `^0.8.28`)

- **Types**
  - `enum Verdict { Unknown, Trusted, Fake }`
- **Key Storage (per article)**
  - `submitter`, `url`, `contentHash`
  - `submittedAt`, `votingEndsAt`
  - `upvotes`, `downvotes`
  - `pool` (wei collected), `rewardPerWinner`
  - `verdict`, `finalized`
  - `ballot[address]` → 0 none, 1 Trusted, 2 Fake
  - `claimed[address]` → if reward claimed
- **Constructor (immutables)**
  - `voteFeeWei` (fixed fee per vote)
  - `votingDuration` (seconds)
- **Core Functions**
  - `computeId(url, contentHash) → bytes32` (deterministic ID)
  - `submit(url, contentHash) → bytes32` (starts the vote window)
  - `vote(id, markFake) payable` (must pay exactly `voteFeeWei`, one vote per address, only before `votingEndsAt`)
  - `finalize(id)` (anyone can finalize after window; **tie → Trusted** by design)
  - `claim(id)` (majority voters pull their reward share; non-reentrant)
  - `get(id)` / `hasVoted(id, user)` view helpers
- **Events**
  - `ArticleSubmitted`, `Voted`, `Finalized`, `Claimed`

**Design choices**
- **Pull payouts**: no loops when finalizing; each winner calls `claim`.
- **Dust**: integer division may leave wei dust inside the contract (by design, to keep logic simple).
- **Tie rule**: breaks toward `Trusted`. Adjust easily if you prefer “no-verdict on tie”.

---

## 🗂️ Project Layout

```
.
├─ contracts/
│  └─ FakeNewsRegistry.sol
├─ ignition/
│  ├─ modules/
│  │  └─ FakeNews.ts
│  └─ parameters.local.json
├─ test/
│  └─ FakeNews.periodic.ts
├─ hardhat.config.ts
└─ package.json
```

---

## ⚙️ Prerequisites

- **Node.js ≥ 22**
- pnpm/npm/yarn
- (Optional) MetaMask or another injected wallet if you want to click-test via browser; **not required** for console/CLI.

Install deps:

```bash
npm i
```

Ensure toolbox is present in `hardhat.config.ts`:

```ts
import hardhatToolboxViem from "@nomicfoundation/hardhat-toolbox-viem";

export default {
  plugins: [hardhatToolboxViem],
  solidity: { version: "0.8.28" },
};
```

---

## 🚀 Run a Local Chain & Deploy

### 1) Start Hardhat node (Terminal A)

```bash
npx hardhat node
```

### 2) Set deployment parameters

Create `ignition/parameters.local.json`:

```json
{
  "FakeNewsModule": {
    "voteFeeWei": "10000000000000000n",  // 0.01 ETH (note the trailing "n")
    "votingDuration": 120                // seconds
  }
}
```

### 3) Deploy with Ignition (Terminal B)

```bash
npx hardhat ignition deploy ignition/modules/FakeNews.ts   --network localhost   --parameters ignition/parameters.local.json
```

Deployed addresses are written to:
```
ignition/deployments/chain-31337/deployed_addresses.json
```

---

## 🧪 Test (Node Test Runner + Viem)

Run all tests:

```bash
npx hardhat test
```

Key testing notes:
- Use **Viem public client** to time-travel:
  ```ts
  const client = await viem.getPublicClient();
  await client.transport.request({ method: "evm_increaseTime", params: [seconds] });
  await client.transport.request({ method: "evm_mine", params: [] });
  ```
- Bigints: compare `1n` to `1n` (or cast via `Number(...)` for small values).

---

## 🖥️ Console: End-to-End Flow (Submit → Vote → Finalize → Claim)

**Open a console bound to localhost:**

```bash
npx hardhat console --network localhost
```

**Submitter (wallet[0])**

```js
const { viem } = await network.connect();
const addrs = require("./ignition/deployments/chain-31337/deployed_addresses.json");
const addr  = addrs["FakeNewsModule#FakeNewsRegistry"];

const wallets = await viem.getWalletClients();
const submitter = wallets[0];
const r = await viem.getContractAt("FakeNewsRegistry", addr, { client: { wallet: submitter } });

const url = "https://example.com/article-1";
const contentHash = "0x" + "aa".repeat(32);
const id = await r.read.computeId([url, contentHash]);

await r.write.submit([url, contentHash]);

const fee = await r.read.voteFeeWei();
```

**Voter 1 (wallet[1]) – vote Trusted**

```js
const voter1 = wallets[1];
const r1 = await viem.getContractAt("FakeNewsRegistry", addr, { client: { wallet: voter1 } });
await r1.write.vote([id, false], { value: fee });  // false => Trusted
```

**Voter 2 (wallet[2]) – vote Fake**

```js
const voter2 = wallets[2];
const r2 = await viem.getContractAt("FakeNewsRegistry", addr, { client: { wallet: voter2 } });
await r2.write.vote([id, true], { value: fee });   // true => Fake
```

**Fast-forward & finalize (back as submitter)**

```js
const client = await viem.getPublicClient();
await client.transport.request({ method: "evm_increaseTime", params: [130] });
await client.transport.request({ method: "evm_mine", params: [] });
await r.write.finalize([id]);

await r.read.get([id]); // inspect verdict, pool, rewardPerWinner
```

**Claim (winner claims; loser reverts)**

```js
await r1.write.claim([id]); // succeeds if in majority
await r2.write.claim([id]); // reverts "not in majority" if minority
```

---

## 🔍 Check Balances (debit/credit reality on localhost)

```js
const publicClient = await viem.getPublicClient();
const { formatEther } = await import("viem");
const before = await publicClient.getBalance({ address: voter1.account.address });
// ... cast a vote paying fee ...
const after  = await publicClient.getBalance({ address: voter1.account.address });
console.log("Δ voter1:", formatEther(before - after), "ETH");
```

- On **vote**: voter’s balance ↓ ≈ `fee + gas`, contract balance ↑ = `fee`.
- On **claim**: winner’s balance ↑ ≈ `rewardPerWinner` (minus gas).

> On **localhost**, ETH is simulated. On real networks, this is real money—handle keys safely.

---

## 🛡️ Security Notes

- **Reentrancy**: `claim` is `nonReentrant`, and state updates precede the external call (CEI pattern).
- **Exact fee**: `vote` requires `msg.value == voteFeeWei`.
- **One vote per address**: enforced via `ballot[voter] == 0`.
- **Finalization**: anyone can finalize after the window; ensure your off-chain flow calls it.
- **Dust**: leftover wei (if any) remains in the contract; add a `sweepDust()` admin/submitter hook if desired.

---

## 🧭 Troubleshooting

- **HHE504: Invalid option `--parameters.voteFeeWei`**  
  Use `--parameters <json file>` (see parameters.local.json).
- **`provider.send` undefined in tests**  
  Use Viem’s `publicClient.transport.request` for `evm_increaseTime`/`evm_mine`.
- **BigInt assertion failures**  
  Compare against `1n` (or cast with `Number` if safe).
- **“already voted” revert**  
  Ensure distinct accounts per vote (`viem.getWalletClients()` and bind per wallet).
- **Network reset**  
  Restarting `npx hardhat node` clears state; redeploy and re-import accounts if using a wallet.

---

## 📜 License

MIT (adjust as needed).

---

## 🗺️ Next Steps (nice to have)

- Pro-rata rewards by stake (variable `msg.value`)
- Submitter deposit & slashing on “Fake”
- Sybil resistance (SBT/allowlist)
- Event indexing + off-chain job to auto-finalize