import { describe, it } from "node:test";
import assert from "node:assert/strict";
import { network } from "hardhat";

describe("FakeNewsRegistry - timed, paid voting", () => {
  it("pays fee, enforces window, finalizes, winners can claim", async () => {
    const { viem } = await network.connect();
    const [w0, w1, w2, w3] = await viem.getWalletClients();

    const fee = 10n ** 16n; // 0.01 ETH
    const dur = 120;

    const registry = await viem.deployContract("FakeNewsRegistry", [fee, dur], {
      client: { wallet: w0 },
    });

    const url = "https://example.com/article";
    const contentHash = ("0x" + "aa".repeat(32)) as `0x${string}`;
    const id = await registry.read.computeId([url, contentHash]);

    await registry.write.submit([url, contentHash], { account: w0.account });

    // cast votes (pay fee & use distinct accounts)
    await registry.write.vote([id, false], { account: w1.account, value: fee }); // Trusted
    await registry.write.vote([id, false], { account: w2.account, value: fee }); // Trusted
    await registry.write.vote([id, true ], { account: w3.account, value: fee }); // Fake

    // ⏩ time travel using viem public client
    const client = await viem.getPublicClient();
    await client.transport.request({ method: "evm_increaseTime", params: [dur + 1] });
    await client.transport.request({ method: "evm_mine", params: [] });

    await registry.write.finalize([id], { account: w0.account });

    const [, , , up, down, verdict, finalized, , , pool, rewardPerWinner] =
      await registry.read.get([id]);

    assert.equal(up, 2n);
    assert.equal(down, 1n);
    assert.equal(verdict, 1); // Trusted
    assert.equal(finalized, true);
    assert.equal(pool, 3n * fee);
    assert.equal(rewardPerWinner, (3n * fee) / 2n);

    await registry.write.claim([id], { account: w1.account });
    await registry.write.claim([id], { account: w2.account });
  });
});
