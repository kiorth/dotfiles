---
name: dft
description: Inspect Quantum ESPRESSO and Slurm projects managed by the espresso CLI. Use for job status, QE input and output inspection, relaxed-structure checks, and failed-job diagnosis on the cluster.
---

# DFT project workflow

Locate the requested project, usually a direct child of `$WORK`. Read
`$WORK/CLAUDE.md` for the shared cluster policy and the project's `CLAUDE.md`
for material-specific decisions and ignored jobs. Read the cluster policy
explicitly even when the project has its own Git root. If `$WORK` is unset,
use the project path supplied by the user to locate its parent policy. If the
project or cluster policy cannot be located, report what is missing.

Read [the shared DFT workflow](workflow.md) for Espresso CLI conventions and
QE checks. This first pass is read-only. Discover the installed CLI flags with
`espresso --help` and the relevant subcommand's `--help`. If the installed
Espresso has no `status` subcommand or cannot access Slurm, report the blocker.

For a job-status check during this pilot, run `espresso status <project> --json`
and use its classification as the source of truth. Use the existing
`.espresso-status.json` to compare against a saved baseline when available.
Report any documented remedies and distinguish ignored paths and missing Slurm
data from actionable failures. The pilot stops at diagnosis and reporting.
Leave jobs, inputs, the retry ledger, and the derived `status.md` block as they
are during the check.

Use the `reporting` skill for the closing report.
