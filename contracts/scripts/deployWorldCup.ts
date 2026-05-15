import { ethers } from "hardhat";

async function main() {
  console.log("Deploying WorldCupBetting...");

  // Deploy ReputationSystem first
  const ReputationSystem = await ethers.getContractFactory("ReputationSystem");
  const reputation = await ReputationSystem.deploy();
  await reputation.waitForDeployment();
  console.log("ReputationSystem deployed to:", await reputation.getAddress());

  // Deploy WorldCupBetting with ReputationSystem address
  const WorldCupBetting = await ethers.getContractFactory("WorldCupBetting");
  const betting = await WorldCupBetting.deploy(await reputation.getAddress());
  await betting.waitForDeployment();
  
  const address = await betting.getAddress();
  console.log("WorldCupBetting deployed on :", address);
  console.log("Here.... Contract Address is :", address);
}

main().catch(console.error);