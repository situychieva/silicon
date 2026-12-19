# PackCheck

AI-powered delivery packing assistant. A merchant imports their menu from screenshots or photos. A packer wears an iPhone that checks each item against the receipt and flags mistakes before handoff.

## Repository layout

| Path | Owner | What |
|---|---|---|
| `apps/mobile/` | Mobile | Flutter iPhone app: merchant onboarding (portrait) and packing mode (landscape) |
| `apps/backend/` | Backend + AI | FastAPI service, SQLite, menu, receipt and packing recognition |
| `contracts/` | Everyone | REST and WebSocket contracts. The single source of truth between mobile and backend |
| `fixtures/` | Everyone | Sample menus, receipts and short recorded footage for tests and the demo |
| `docs/` | Everyone | Plans and notes |

## How we work

- **One feature per PR into `main`.** Keep PRs small and merge them fast.
- Branch names: `mobile/<nn>-<feature>`, `backend/<feature>`, `ai/<feature>`.
- PR title prefix: `[mobile]`, `[backend]`, `[ai]` or `[contracts]`.
- **Contract changes go first.** If an endpoint or message shape changes, update `contracts/` in its own PR (or the same PR) and tag the other side for review.
- `main` must always build. Each app gets its own CI workflow, filtered to its own folder.

## Contracts

- [`contracts/api.md`](contracts/api.md): REST endpoints and JSON shapes
- [`contracts/ws-packing.md`](contracts/ws-packing.md): packing WebSocket messages

Both are **drafts** until mobile and backend sign off in the first two hours.
