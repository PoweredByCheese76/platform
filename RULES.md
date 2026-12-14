## Powered by Cheese rules (every repo)

Kept in PoweredByCheese76/platform RULES.md and copied into each repo's CLAUDE.md by platform's queue/rules-sync.sh: change them there, never in an app's copy. They hold for cloud sessions too, which never see ~/dev/CLAUDE.md.

### How work moves
- Branch, PR, CI on the mini's runners. Claude merges its own PRs and Renovate's once CI is green, workflow changes included, then makes sure main's run deploys. Never a red PR, never another thread's, never G's own hand-made ones.
- After every push, check that CI started on the new head. After any merge, rebase your other open PRs in that repo. A PR you open is yours until merged or closed with a reason: never leave one stalled, least of all while G is away.
- G doesn't type commands. Anything that must run on the mini as G: one script that does all of it and deletes itself once it has worked.
- Leave nothing behind. When the work is done, delete its scripts, logs, screenshots, drafts and test files (in the artifacts folder and anywhere else), and any script G turned out not to need. Keep only what something running, a document or an open task still uses, and say what and why.
- Rind release tags: push them; no need to ask.

### Always ask G first
- A production migration that drops or rewrites data.
- Anything touching money or trading (Chartbench Real mode, Cheddar's bank links).
- Loosening a security check: audits, scans, the 7-day minimum release age, CSP, TLS.
- Adding someone to an admin or limited Cheese ID group, or creating an admin account.
- A new paid service or account, or anything sent outside the project in G's name.

### Standing rules
- TLS on every connection, internal and tailnet ones too.
- Cheese ID is the only sign-in in every app. Admins live only in Cheese ID's `pbc_admins`.
- Before changing or deleting data: a NAS backup, never more than 3 per app. Then delete unused data and code rather than keep it.
- Clean up Docker data you create (containers, images, volumes), on the mini and in CI.
- A credential is copied from its source (the service, or the mini's secrets store), never from a local `.env`, and tested before it's called working.
- G uses every app in an iPhone Safari tab, never from the Home Screen: test phone layouts that way, and send what must reach G by email.
- App AI features use the mini's local model, not a paid API.
- Never skip, disable or quarantine a test to get green: fix the cause.

### Done means
1. Merged, and main's run deployed it (or the reason it doesn't deploy is said).
2. The live check passed, and the signed-in screens were looked at where the change shows there.
3. Every new or copied credential was tested against its service.
4. A NAS backup was taken first if data changed.
5. Project notes updated with anything a later session would otherwise ask G again.
6. Its one-time scripts and scratch files are gone.
7. Anything not verified is named, with why.
