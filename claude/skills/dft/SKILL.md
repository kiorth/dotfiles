---
name: dft
description: 'Quantum ESPRESSO workflow agent for this cluster - edit/generate QE inputs and Slurm scripts via the `espresso` CLI, verify the relaxed structure is the one being used, diagnose failed runs via the mechanical RETRY/HUMAN classifier, submit jobs, and keep the one-per-project status.md notebook. Use for any QE/pw.x/ph.x task: creating scf/relax/vc-relax/bands/dos/phonon/elph/sfw/doping inputs, checking .pwo outputs, writing or submitting master.sh, "why did this job fail", "check on my jobs", or updating status.md. Job state comes from `espresso status`, not from reading status.md.'
---

# DFT agent (Quantum ESPRESSO)

Drive the user's own `espresso` CLI. Never hand-write a `.pwi` or a Slurm script when a
CLI subcommand can generate it, and never write ad hoc analysis scripts or plots unless
explicitly asked.

## 0. Orientation (do this first, every time)

- `$WORK` is the environment variable of that name; it differs per cluster. Read it
  with `echo $WORK` and never assume a fixed path.
- **A project is an immediate child directory of `$WORK`** (e.g. `$WORK/KNbO3`,
  `$WORK/theo-failure-tests`, `$WORK/Nb`). Everything below it — space groups,
  `doping/`, `ce/`, individual configs — belongs to that one project.
- **`<project>/status.md` is the project notebook. Exactly one per project.**
  It holds parameters, results, interpretation and the findings that cost time to
  learn. It is *not* the source of truth for job state.
- **Job state comes from `espresso status`**, which derives it from the filesystem
  and Slurm. Run it before doing anything else; read `status.md` for the physics
  context and for what has already been tried and why.
- `$WORK/CLAUDE.md` carries the retry policy. Follow it: act on `RETRY`, escalate
  `HUMAN`, and do not ask permission for bookkeeping.

Discover the toolset with `espresso --help` and `espresso <cmd> --help` rather than
guessing flags. The CLI changes often enough that any list written here goes stale;
`qmap -t espresso` prints the current tree.

## 1. Generating / editing inputs

`SYSTEM.INFO` is the central config (NAME, CUTOFF, ECUTRHO, SMEAR, KGRID, EXCHANGE,
NBANDS, PSEUDO_DIR, ATOMIC_SPECIES, ATOMIC_CRYST_POSITIONS, LATTICE, QE_CRYST_PATH).
Workflows read it from the cwd unless `--system-info` is given.

- Create/refresh it from a structure or a QE file: `espresso system-info <file>`;
  update in place with `espresso system-info update`.
- Generate a workflow: `espresso input {scf|relax|vc-relax|bands|dos|phonon|elph|fermi|sfw|doping} [opts]`.
  This writes `results_<workflow>/` plus `master.sh`. **It never runs anything.**
- Override a SYSTEM.INFO value for one run with `--set KEY=VALUE` (repeatable) instead
  of editing SYSTEM.INFO, unless the change is meant to be permanent.
- To derive a new calculation from an existing input (preserving DFT+U, Hubbard, custom
  settings): `--from-input <path.pwi>`.
- `--max-time` sets QE's `max_seconds`; Slurm time is automatically `max-time + 1h`
  unless `--slurm-time` is also given. Prefer setting `--max-time` so QE stops cleanly
  and can restart, rather than being killed by Slurm.

### Resource defaults

Resolution order, lowest to highest priority:
1. Built-in `generic` profile (`espresso/slurm/profiles.py`) — per workflow nodes/ntasks/mem/time.
2. `~/.config/espresso/espresso-cluster.json` — cluster prelude (module purge; triton/2024.1-gcc;
   python/3.11.6; gcc/12.3.0 openmpi/4.1.6; activate `$PYTHON_ENVS/espresso`) and per-workflow
   overrides (currently `vc-relax` and `phonon`: 2 nodes / 80 tasks / 108:00:00; `sfw-*`: 2 nodes).
3. Explicit `--slurm-*` / `--max-time` / `--kppra` / `--nbnds` flags.

Read both sources before reporting what was changed — do not assume the built-in profile
is what applied.

### Cluster hardware and partition caps (Triton)

| partition | nodes | cores/node | mem/node | MaxNodes |
|---|---|---|---|---|
| `batch-milan` | 32 | 128 | 510000 M | **2** |
| `batch-skl` | 46 | 40 | 191000 M | 16 |
| `batch-csl` | 48 | 40 | 191000 M | 16 |
| `batch-hsw` | 16 / 54 | 24 | 257660 M / 128640 M | 16 |
| `batch-bdw` | 8 | 28 | 128650 M | 16 |

Every batch partition is `TIMELIMIT 5-00:00:00`; `hugemem` is 1 node / 80 cores / 2048000 M / 3 d.

- **Default to a normal node; ask before high memory.** Size every request to fit a standard
  40-core, 191000 M node (≤ ~4.5 G/core at 40 tasks). First cut the memory need instead
  (fewer parallel processes, a band window, more nodes for distributed QE memory). If a job
  still seems to need more than a normal node holds, or a milan or hugemem placement, **ask the
  user first**: give the measured or estimated peak and how it was derived. Never request
  more than the estimate plus ~30 % headroom (user correction, 2026-10-28: a ~150 GB estimate
  was requested as 400 GB on milan).

- **`batch-milan` caps at 2 nodes.** Any job needing >191000 M per node can *only* land on milan,
  so it is simultaneously memory-bound to milan and capped at 2 nodes there. For such a job
  "add more nodes" is not a lever — check `scontrol show partition <p> | grep MaxNodes` before
  proposing one. Symptom of exceeding it: `sbatch: Requested node configuration is not available`.
- Scale inside the cap with **tasks per node** instead. Big-memory QE jobs routinely sit at 20 of
  milan's 128 cores because `--mem-per-cpu` is the binding constraint, leaving 84% of the node
  idle. Raising `--ntasks-per-node` while lowering `--mem-per-cpu` by the same factor holds
  memory/node constant and multiplies the ranks.
- The submit filter rewrites `Partition=` to all five batch partitions no matter what you asked
  for. A memory request only milan can satisfy therefore parks on `Reason=BadConstraints` until
  milan frees. That is normal, not terminal — confirm with
  `sbatch --test-only <same flags> --partition=batch-milan --wrap="true"`, which names the nodes
  and an estimated start if the shape is satisfiable at all.

### `Insane message length` — a burst, not a bad node

Multi-node task launch sometimes dies within seconds to minutes with:

```
srun: error: slurm_receive_msgs: [<node>] failed: Insane message length
srun: error: Task launch for StepId=... failed on node <node>: Header lengths are longer than data received
srun: error: Application launch failed: Insane message length
```

Slurm `ExitCode 240:0`, elapsed measured in minutes. **Do not conclude the node is bad, and do
not add it to `--exclude`.** Measured on this cluster (2026-09-12), these failures cluster in
*time*, not by node: bursts on 09-04 (milan[1,16], 5 tasks), 09-06 (skl[3,35], 8), 09-07
(milan[14,21], 1) and 09-12 (milan[7,18], 12). Within a burst the same pair recurs only because a
job that dies in seconds frees its nodes instantly and the next queued task is handed the same
pair — a feedback loop that looks exactly like a node fault and is not one.

Check before blaming a node — all three are quick and all three refuted it here:

```
squeue -w <node> -o "%.12i %.10u %.10T %.12M %.6D"   # other users running fine on it right now?
sacct -S <date> -u $USER --format=JobID,State,Start,Elapsed,NodeList%20 -X   # did MY jobs ever succeed on it?
```

milan18 had run a 2-node ph.x for 3d17h, and milan7 for 1d09h, days before each was accused.

**Excluding does not help; it relocates.** The standing list grew milan1,16 → +skl3,35 →
+milan14,21 → +milan7,18, and each addition was followed by the next burst on the next pair.
A recurring burst is a cluster-side condition to report to the admins, not something `--exclude`
fixes. The cheap response is to resubmit — the work is restartable and `tmp/` survives.

Note `srun prog > out` **truncates `out` even when srun dies instantly**, so the victim is left
with a 0-byte output and no log. Diagnose these from the Slurm log and `sacct`, never from the
empty output file.

### Restarting a single failed irrep

`cd <para_*/q*/irr_*_*> && sbatch <workflow root>/phonon_array_single.sh` — exactly what
`espresso check para_elph` prints at the end of its report. That script is generated from
`espresso/defaults/scripts/phonon_array_single.sh.j2`; it takes no arguments and is submitted
*from inside* the irrep folder, which is how it finds `ph.pwi` and its own `tmp/`.

**Do not hand-write a replacement for it.** Resource changes belong in the SLURM_* values the
template already exposes, or as `sbatch` flags at submit time. Anything the template cannot
express — `-nk`, a different `srun` form — is a change to the template and its generator in
`espresso/qe/parallel.py`, so every future workflow gets it too. A bespoke one-off script in a
project directory is the wrong unit of work and will drift from what the CLI produces.

### Parallelising ph.x — k-point pools

`srun ph.x` with no `-nk` runs `npool=1`: pure plane-wave parallelism, walking every k-point
serially. Check any `.pwo` for the line `R & G space division: proc/nbgrp/npool/nimage`. For DFPT
the linear solve is ~95% of the wall time (`ch_psi` in the final timing block) and parallelises
over k almost perfectly, so pools are the highest-value flag available.

- No template currently emits `-nk`, so using pools means adding it to
  `phonon_array_single.sh.j2` / `phonon_array.sh.j2` and their renderer — not editing a
  generated script in place, and not writing a new one.
- Choose pools so that **procs-per-pool stays equal to a shape already proven to run**. Per-rank
  G-space memory is set by procs-per-pool, not by total ranks; holding it fixed and adding pools
  buys near-linear speedup while *lowering* per-rank memory, since each pool stores fewer k-points.
  A run proven at 40 procs / 189 k-points becomes 80 ranks `-nk 2` = 2 pools × 40 procs / 95 k each.
- Pools are legal for `electron_phonon='interpolated'`. The `npool.ne.1` guard at
  `PHonon/PH/phq_readin.f90:828` fires only for `elph_mat` (Wannier/EPW).
- **`-nimage` is barred outright for el-ph** (`phq_readin.f90:839`). Do not reach for it.
- Changing `-nk` between runs is safe: ph.x reads the *collected* `.save` and redistributes
  ("Reading collected, re-writing distributed wavefunctions").

When an irrep times out at `max_seconds`, the levers are, in order: pools (`-nk`), more
tasks/node, then looser `tr2_ph`. Never more walltime — 5 d is the cluster maximum.

**First check `max_seconds` is what you think it is, across the whole tree.** A para tree's
`ph.pwi` files are generated at different times and drift apart, so a "timed out" irrep may simply
carry a smaller budget than its own allocation allows:

```
for f in para_elph/q*/irr_*/ph.pwi; do grep -oP 'max_seconds\s*=\s*\K[0-9]+' $f; done | sort | uniq -c
```

More than one value means some irreps are discarding walltime they were granted. Raising it is
physics-neutral, and a pending job picks up an edited `ph.pwi` at start — no resubmit needed.

## 2. Mandatory relaxed-structure check

If the tree contains a relaxed structure, **confirm before submitting** that the new
calculation is built on it, not on the raw CIF or a stale cell. This has silently gone
wrong repeatedly in this project.

Look for: `SYSTEM.RELAXED.INFO`, `*-relaxed.cif`, `vc-relax/results_vc_relax/*.vc-relax.pwo`,
`*/results_relax/*.relax.pwo`. Then run:

```
espresso check compare <relaxed.pwo> <new_input.pwi> [<raw.cif>]
```

Put the **relaxed structure first** — every other row is measured against row 1.

Read three things from the table, not one:

- **cell columns** (`a b c α β γ`) — a scale or shape difference;
- **`Δmax(Å)`** — the largest per-atom displacement from row 1. This is the column that
  catches a stale structure whose *cell* happens to match: the ferroelectric phases differ
  from the paraelectric parent mainly by internal displacements at a nearly unchanged cell,
  and before this column existed such a pair rendered byte-identical rows. A dash means no
  number could be measured, and a footnote says why (composition, space group, or atom
  count differs) — a dash is not a pass.
- **`same as`** — the first earlier row this one is indistinguishable from. Two rows can
  carry the same Δmax and still be different structures equidistant from row 1; only this
  column tells them apart.

State explicitly whether the new input matches the relaxed structure, quoting Δmax. If it
does not, **stop and say so** before submitting.

**The command always exits 0**, by design — it reports facts and leaves the judgement to
you. Never treat a successful exit as a pass; read the table.

A `Species` block appears under the table for spin-polarised QE files, naming each species,
its site count in the standardized cell and its `starting_magnetization`. Check it whenever
the system is magnetic: a `SYSTEM.INFO` can carry split labels like `Fe1`/`Fe2` while having
lost the moments that give them meaning, which makes a ferrimagnet run non-spin-polarised.
Moments read from a `.pwo` are what the run actually used; those from a `.pwi` or
`SYSTEM.INFO` are only what is intended next.

Also verify the functional actually used, not the one claimed: `SYSTEM.INFO` may say
`EXCHANGE='pbe'` while the pseudopotentials in `PSEUDO_DIR` are PBEsol. Grep the reference
`.pwo` for `Exchange-correlation=` and compare. Pseudos in
`$WORK/KNbO3/pseudo/` were switched from PAW-PBEsol to PBE on **2026-06-23** — any run
older than that is PBEsol regardless of what SYSTEM.INFO says.

## 3. Post-generation summary

After generating files, always print a short summary — no more than this:

1. **Files written** — path and one-line purpose each (`results_scf/X.scf.pwi`, `master.sh`, …).
2. **Non-default parameters** — a compact list of every value that differs from the
   defaults resolved in §1, in `key: default → used` form. Say "none" if nothing differs.
3. **Structure check** — the one-line verdict from §2.
4. **Submit command** — the exact `sbatch` line, not run.

## 4. Checking outputs and diagnosing failures

`espresso check <file>` handles `SYSTEM.INFO`, `.pwi`, `.pwo`, and `para_phonons`/`para_elph`
trees; for a `.pwo` it prints status, energetics, pressure, max force, lattice and position
changes, and initial/final space group. Use it before reading raw output.

**A run is only complete if `JOB DONE.` is present AND `Maximum CPU time exceeded` is
absent.** Slurm reporting `COMPLETED` is not sufficient — QE prints `JOB DONE.` even when
it stopped itself at `max_seconds`. This exact false positive has bitten this project
several times. Check both:

```
grep -c "JOB DONE\." out.pwo; grep -c "Maximum CPU time exceeded" out.pwo
```

When a calculation failed, report **the actual error text**, then the cause, then a
concrete fix.

The signature → cause → fix table now lives in
`espresso/defaults/failure_signatures.toml`, as data. `espresso status` reads it to
classify each failure as **RETRY** (walltime, node failure, preemption, stale
scratch, launch fault — resubmitting with the named knob is correct) or **HUMAN**
(SCF non-convergence, OOM, `cdiaghg`, missing pseudopotential, malformed input,
unconverged bands, `ECUTRHO` too low, symmetry mismatch — resubmitting unchanged is
pointless).

To see the current table:

```
espresso status --json    # each row carries signature, cause, fix and remedy
sed -n '1,40p' "$(python -c 'from espresso.defaults.config import get_signatures_path as g; print(g())')"
```

**Add a new failure mode by editing that TOML, not by editing this file or writing
new conditionals.** A row needs `id`, `match`/`regex`, `where`, `verdict`, `cause`,
`fix`, `priority`, and a `remedy` if it is RETRY. Priority decides which signature
wins when several match, which is what keeps `Maximum CPU time exceeded` ahead of a
bare `JOB DONE.`.

For `ph.x`, the classifier in `espresso/post/grep.py:ph_job_status` returns
`done` / `failed (no convergence)` / `failed (bad termination)` / `failed (early stop)` /
`timed out` / `incomplete`.

Never resubmit an unchanged job that has already failed twice for the same reason without
saying so and proposing an actual change.

## 5. Submitting

**A new calculation needs a go-ahead. A resubmission of a RETRY-classified failure
does not** — see the retry policy in `$WORK/CLAUDE.md`.

For a new calculation:

1. Show the resource block and the submit command; get the user's go-ahead.
2. `sbatch master.sh` (or `array_submit.sh` for array studies) from the job directory.
3. Capture the returned job id.
4. Record it: `espresso status record <job-dir> --jobid <id>`.

For a resubmission of a `RETRY` classification: apply the remedy the classifier
names, submit, and record it with `--outcome RETRY` so the budget is spent:

```
espresso status record <job-dir> --jobid <id> --outcome RETRY
```

Then report it at the next `/check` rather than interrupting. The budget is **5 per
job directory**; past that, escalate regardless of class. Never resubmit an unchanged
input that has already failed twice for the same reason.

## 6. status.md — the project notebook

**One per project, at `<project>/status.md`.** It is a lab notebook: parameters,
results, interpretation, and the findings that cost time to learn. That content is
written by hand. **Always show the proposed edit as a diff and ask permission before
writing any of it**, including appending a single line.

The job list is no longer hand-maintained. It lives in a derived block that
`espresso status --markdown` owns:

```markdown
<!-- espresso-status:begin -->
| path | jobid | slurm | steps | class | retries |
|---|---|---|---|---|---|
| `spg_160_R3m/bands` | 19779812 | TIMEOUT | 2/3 | RETRY | 1/5 |
<!-- espresso-status:end -->
```

Regenerate it with `espresso status write` (add `--dry-run` to preview). That
command rewrites only the marked region and **refuses to write at all** if any
line outside it would change, so it is safe to run unattended. Do not splice the
block by hand. **Never edit anything outside the markers without asking.** Facts go in the block; reasoning goes in the human sections, keyed by the
same job-dir path:

```markdown
## Notes
- `q1/irr_55_55` — 19981733 timed out at iter 26, |ddv_scf|^2=1.544E-20 vs
  tr2_ph=1e-20, ~2 iterations short.
```

### Consolidating stray status.md files

If a `status.md` exists anywhere below the project root: read it, merge the
still-relevant content into `<project>/status.md`, show the merge as a diff and ask
permission to write, **then ask separately** for permission to delete the stray.
Never delete before the merge is written.

### Wavefunctions: keep the `.save` copy, never the scratch copy

A finished pw.x run holds every wavefunction twice: the collected IBZ copy
`<outdir>/<prefix>.save/wfcN.dat` (one per stored k-point; what quaffle, ph.x and
pw2wannier90 restarts read) and the per-process scratch copy `<outdir>/<prefix>.wfc1 …
.wfcN` next to it. After a successful run the scratch copy is a pure duplicate (it halved
the quaffle project, 824 GB, 2026-10-28). Charge density and XML are a few MB; no gain there.

- Delete `<prefix>.wfc[0-9]*` outside the `.save` only when the run finished cleanly
  (`espresso status` OK, not `JOB DONE.` alone) **and** the `.save` holds as many
  `wfcN.dat` as `<nks>` in its `data-file-schema.xml`. Delete by explicit path.
- A `.save` with no `wfcN.dat` (runs with `wf_collect=.false.` under old templates, e.g.
  the Ga and Mg satellite runs in quaffle) means the scratch files are the **only** copy:
  never delete them.
- Never touch the scratch files of a running or pending job, or of one whose downstream
  step (nscf restart, pw2wannier90 on the same outdir) has not run yet.
- `--keep-tmp` (quaffle inputs) keeps the `.save` wavefunctions; it is not a reason to
  keep the scratch copy.

## 7. Checking on jobs

Run `espresso status` — do not reconstruct job state by hand from `sacct` and
`status.md`.

```
espresso status                     # the project containing the cwd
espresso status $WORK/KNbO3         # a named project
espresso status --needs-action      # only RETRY / HUMAN / UNKNOWN
espresso status --json              # machine-readable
```

It walks the project, joins `squeue`/`sacct` by `WorkDir` (two subprocess calls for
the whole scan), applies the §4 completion rule per step, and classifies each job
directory as `OK` / `RUNNING` / `PREPARED` / `RETRY` / `HUMAN` / `UNKNOWN` with a
reason and a suggested remedy. It is read-only: it never submits, and the only file
it writes is the retry ledger, under `--record`.

Then apply the retry policy in `$WORK/CLAUDE.md`: act on `RETRY`, escalate `HUMAN`,
never treat `UNKNOWN` as success. Report a short table of what changed, and refresh
the derived block with `espresso status write`.

**The block covers QE job directories only.** Anything submitted from another
directory — python drivers, post-processing, cross-project scripts — is attributed
to wherever its Slurm `WorkDir` points, and will not appear. Track those by hand in
the human sections, and say so there, or a future reader will read the block as
complete coverage when it is not.
