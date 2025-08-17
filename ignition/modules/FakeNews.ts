import { buildModule } from "@nomicfoundation/hardhat-ignition/modules";

export default buildModule("FakeNewsModule", (m) => {
  // configurable via --parameters.* at deploy time
  const voteFeeWei = m.getParameter<bigint>("voteFeeWei", 10n ** 16n); // 0.01 ETH
  const votingDuration = m.getParameter<number>("votingDuration", 120); // 1 hour

  const registry = m.contract("FakeNewsRegistry", [voteFeeWei, votingDuration]);

  return { registry };
});
