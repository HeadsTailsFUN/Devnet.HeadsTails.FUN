# HTS test-token model

The official Devnet token is HeadsTails (HTS), classic SPL Token Program, six decimals, with a verified supply of 1,000,000,000 HTS (1,000,000,000,000,000 raw units). See the [Devnet mint](https://explorer.solana.com/address/HiteMiqxQG1GjLGDmvV1JmVyR9ayWm46ZjhjHzJrN9R4?cluster=devnet) and the [metadata and issuance transaction](https://explorer.solana.com/tx/4GJSPGwqH6QWthcTvxxWJs6jYRA5r3sfVTBor7Qg7viw3c51HfypGgJz6GTAGLbmTnZsSqAvQrCNrrv4WtD7Egns?cluster=devnet). Mint and metadata update authorities remain with the owner and freeze authority is absent. Beneficiary allocations and vesting remain plans. HTS intake is open in the public Devnet beta for the $1 and $10 simulated rooms. Legacy intake is paused.

| Reserved allocation | Percent | HTS |
|---|---:|---:|
| Founder | 15% | 150,000,000 |
| Team | 5% | 50,000,000 |
| User rewards | 30% | 300,000,000 |
| Ecosystem | 15% | 150,000,000 |
| Treasury | 15% | 150,000,000 |
| Liquidity | 15% | 150,000,000 |
| Initial community | 5% | 50,000,000 |
| Total | 100% | 1,000,000,000 |

These are planning reservations, not evidence of transfers. Unselected beneficiary destinations remain unselected. The proposed founder policy is a twelve-month cliff followed by thirty-six months of linear vesting; a written policy is not an on-chain lock. Final owner-approved custody and supply reconciliation are required before distribution. Revoking mint authority is a separate irreversible decision.

The finite user-rewards allocation funds a one-time welcome grant of 10,000 test HTS per eligible wallet and mint, subject to availability. Claims transfer existing tokens. Historical claims stay consumed. Gameplay Points remain +5 for a win and +2 for a loss, subject to the website's daily gameplay cap and referral rules.

The [token image](https://headstails.fun/assets/token/hts.png) preserves the existing combined project coin logo. The [metadata JSON](https://headstails.fun/hts-token.json) is publicly reachable on the canonical domain. As of 3 December 2026, the on-chain metadata record still points to the earlier Vercel hostname, which prompts for Vercel sign-in. Wallet display may therefore vary. Updating the on-chain reference requires a separate action by the metadata update authority.
