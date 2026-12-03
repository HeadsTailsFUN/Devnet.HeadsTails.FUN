# HeadsTails Devnet software license scope

Copyright 2026 HeadsTails.

The original HeadsTails Devnet software described below is licensed under the [Apache License, Version 2.0](LICENSE). The paths are relative to this repository. The scope applies to the listed source files and HeadsTails' contributions in them.

| Component | Covered paths |
| --- | --- |
| Devnet program | Rust source in `programs/heads-or-tails/src/` |
| Web application | TypeScript, TSX and CSS source in `apps/web/app/`, `apps/web/components/` and `apps/web/lib/`, plus `apps/web/middleware.ts` and `apps/web/middleware.test.ts` |
| SDK, keeper and indexer | TypeScript source in `packages/game-sdk/src/`, `packages/game-sdk/tests/`, `packages/keeper/src/` and `packages/indexer/src/`, plus the Devnet IDL at `packages/game-sdk/src/idl.json` |
| Database code | SQL source in `supabase/migrations/` and `supabase/tests/` |
| Scripts and verifier | JavaScript modules in `scripts/`, plus `tools/fairness/build.cjs`, `tools/fairness/capture.ts`, `tools/fairness/standalone.tsx` and `tools/fairness/verify.ts` |

## Excluded material

- HeadsTails names, marks, logos, character designs, illustrations, game artwork, marketing materials and other brand assets are outside the software grant, including branding embedded in covered files. Apache License 2.0 section 6 applies to trademarks.
- Files in `apps/web/public/`, images and icons under `apps/web/app/`, the web app manifest, recorded fixtures, and content outside the covered paths are outside this grant.
- Vendored code, dependencies, fonts, third-party images, wallet marks and other third-party material retain their respective terms. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and the upstream notices included in the repository.
- This license covers the specified software in the public Devnet repository. It does not cover any separate Mainnet codebase or private project material.
