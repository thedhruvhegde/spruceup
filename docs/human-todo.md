# Human tasks

Things the agents can't or shouldn't do. Ordered by when they block work.

## Blocking soon

- [ ] **Create a GitHub repository and connect it to the build session** so the scaffold can be pushed and CI can run. Today the repo is a local git repo only.
- [ ] **Open Roblox Studio once with Rojo** (`rojo serve`) and confirm the place builds. Run the require-by-string smoke test on server *and* client (A-5, D-009).
- [ ] **Tint test in Studio** (TA-2, D-006): the agents can render in Blender but can't see the Roblox renderer.
- [ ] **Allow create.roblox.com and devforum.roblox.com** in the build environment's network settings, so API facts can be re-verified from full pages instead of search excerpts (D-010).

## Before art upload (A1)

- [ ] Create the Roblox group or account that will own the experience and assets. Supply `ROBLOX_CREATOR_ID` and an Open Cloud API key with the `asset:read` and `asset:write` scopes as **secrets**, never in the repo.
- [ ] Approve each contact sheet in `docs/art/review/` before its batch is uploaded.

## Before publishing

- [ ] Name clearance: search Roblox for "Spruce Up" and check trademark databases in your launch regions. Pick a fallback from Nook Showdown, Dream Den or Decor Duel if needed.
- [ ] Decide whether the wall canvas launches with free-form drawing or stamps only (brief §20.3). If the EditableImage renderer is wanted, the experience owner needs 13+ ID verification (D-005).
- [ ] Configure the experience's age guidelines questionnaire, its chat settings, and the Robux products and passes. Put the product ids in `data/store.json`.
- [ ] Payouts, DevEx, the group revenue split.
- [ ] Icon and thumbnails. The agents can draft renders; a human approves them.
- [ ] Recruit playtesters and run the sessions (brief §19B). Real-player testing can't be done by the agents.
