---
name: zine-ship
description: Use when the user says "ship it" or asks to merge completed Zine work. Ship through a ready PR, merge after required checks pass, and verify the exact post-merge workflows and applicable production health. For merged native app changes, publish to Erik Internal in TestFlight by default or build and install locally on the physical iPhone when explicitly requested.
---

# Ship Zine

Carry finished work through GitHub and complete the delivery that applies to the merged change.

## 1. Confirm scope and source

1. Read the repository `AGENTS.md` instructions and inspect `git status -sb`, the relevant diff, recent commits, and remotes.
2. Preserve unrelated user changes. Stage only the intended files; isolate the work in another worktree if scope cannot be separated safely.
3. Fetch `origin/main` and confirm whether the work is based on the current remote main. Integrate current main before publication when needed, then rerun affected validation. Never discard work with a destructive reset.
4. Create a concise `codex/...` branch when the checkout is detached or the current branch is unsuitable.

## 2. Validate and publish a ready PR

1. Run checks proportional to the change plus the repository-required pre-push gates. For native UI work, include focused native tests and `git diff --check`. Follow the local-development skill for applicable Simulator verification before merge. Local iPhone delivery is a separate post-merge step.
2. Commit only the scoped changes with a Conventional Commit message.
3. Push the branch and let the repository hooks complete. Fix failures before continuing.
4. Create a non-draft PR targeting `main`. Use a Conventional Commits title and include `Summary` and `Validation` sections with actual outcomes.
5. Verify the PR with `gh pr view`, including `isDraft`, `baseRefName`, `headRefOid`, `mergeStateStatus`, `mergeable`, and `statusCheckRollup`.

## 3. Wait, fix, and merge

1. Watch every check with `gh pr checks <pr> --watch --fail-fast=false`.
2. If a check fails, inspect its job and logs before changing code. Fix in-scope failures, rerun relevant local checks, commit, push, and resume watching. Rerun a job only when evidence indicates infrastructure flakiness.
3. Merge only when the PR is non-draft, every required check is complete and acceptable, and GitHub reports `mergeStateStatus=CLEAN` and `mergeable=MERGEABLE`.
4. Squash-merge by default unless the repository or user requires another strategy.
5. Read back `state=MERGED`, `mergedAt`, and the exact `mergeCommit.oid`. Fetch `origin/main` and confirm it resolves to that merge SHA.

## 4. Verify merged main

1. List workflows for the exact merge SHA with `gh run list --branch main --commit <merge-sha>` and watch every triggered required workflow through completion.
2. Do not stop after the merge command or infer post-merge success from PR checks.
3. Check workflow path filters for the actual diff. For a triggered [primary API release](../../../.github/workflows/api-next-release.yml), watch verification, staging, and production for the exact merge SHA. Check both environments’ `/health` readback for `status`, `releaseSha`, and `deploymentId`, and follow [API operations](../../../apps/api/docs/operations.md#verify-the-released-api) for acceptance checks on affected behavior.
4. For other triggered deployments, watch the matching Worker or web workflow and verify the serving deployment with the relevant repository diagnostics.

## 5. Deliver merged iOS changes

For a merged change to the supported app in `apps/ios`, use the exact merge SHA and start delivery after required post-merge workflows pass. Documentation-only and other changes without a native product change finish with GitHub verification and any applicable deployment. The scheduled TestFlight job uses its own [source-tree eligibility checks](../../../docs/testflight-release.md).

- **Default for iOS changes.** Follow [zine-testflight](../../../.agents/skills/zine-testflight/SKILL.md) to build and distribute the merged source to Erik Internal. Follow the release workflow’s review and approval requirements and verify that the exact build is ready and assigned to the internal group.
- **When Erik explicitly requests a local build and install.** Follow [zine-mobile-preview-deploy](../zine-mobile-preview-deploy/SKILL.md) from a clean checkout at the merge SHA. If the phone is unavailable, report the local delivery blocker. Merge readiness is independent of device availability.

## 6. Report completion

Report the PR URL, exact merge SHA, remote main readback, PR checks, post-merge workflows, and applicable deployment and production readback.

For TestFlight, report the source SHA, version/build, manifest path, processing state, and verified internal-group assignment. For local delivery, report the signed build, signature verification, installation, and launch separately. Report Simulator interaction and visible UI observations when performed.
