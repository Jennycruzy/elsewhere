// The visitor's own browser wallet (window.ethereum): switch to the right test network, send one transaction per
// click, wait for its receipt. Nothing is signed that the visitor did not click, and each one shows in the wallet first.
import { NETWORKS, short } from "./chain.js";

export const CHAIN_HEX = { base: "0x14a34", unichain: "0x515" };
const ADD_CHAIN = {
  base: { chainId: "0x14a34", chainName: "Base Sepolia", nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 }, rpcUrls: ["https://sepolia.base.org"], blockExplorerUrls: ["https://base-sepolia.blockscout.com"] },
  unichain: { chainId: "0x515", chainName: "Unichain Sepolia", nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 }, rpcUrls: ["https://sepolia.unichain.org"], blockExplorerUrls: ["https://unichain-sepolia.blockscout.com"] },
};

export const eth = () => window.ethereum;

export const txLink = (net, h) => `<a href="${NETWORKS[net].tx}${h}" target="_blank" rel="noopener">${short(h)}</a>`;

export async function connect(net) {
  if (!eth()) throw new Error("No browser wallet found. Install one (MetaMask, Rabby, Coinbase Wallet) and reload.");
  const [account] = await eth().request({ method: "eth_requestAccounts" });
  await ensureChain(net);
  return account;
}

export async function ensureChain(net) {
  const want = CHAIN_HEX[net];
  const have = await eth().request({ method: "eth_chainId" });
  if (have.toLowerCase() === want) return;
  try {
    await eth().request({ method: "wallet_switchEthereumChain", params: [{ chainId: want }] });
  } catch (e) {
    if (e.code === 4902 || /Unrecognized|not added/i.test(e.message || "")) {
      await eth().request({ method: "wallet_addEthereumChain", params: [ADD_CHAIN[net]] });
    } else throw e;
  }
}

// Send one transaction and wait for it. `log(html)` returns an element whose text is updated as it confirms.
export async function send(net, from, to, data, label, log) {
  await ensureChain(net);
  const hash = await eth().request({ method: "eth_sendTransaction", params: [{ from, to, data }] });
  const line = log(`${label}: waiting for ${txLink(net, hash)}`);
  for (let i = 0; i < 90; i++) {
    const r = await eth().request({ method: "eth_getTransactionReceipt", params: [hash] }).catch(() => null);
    if (r) {
      if (r.status !== "0x1") {
        line.remove();
        throw new Error(`${label} reverted (${short(hash)})`);
      }
      line.innerHTML = `${label}: confirmed ${txLink(net, hash)}`;
      return { hash, block: parseInt(r.blockNumber, 16) };
    }
    await new Promise((res) => setTimeout(res, 1000));
  }
  throw new Error(`${label} not confirmed after 90 s`);
}
