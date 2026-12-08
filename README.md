# ggen_igniter

[![Hex.pm Version](https://img.shields.io/hexpm/v/ggen_igniter.svg)](https://hex.pm/packages/ggen_igniter)
[![Hex Docs](https://img.shields.io/badge/hex-docs-purple.svg)](https://hexdocs.pm/ggen_igniter)
[![License](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Toolchain](https://img.shields.io/badge/Elixir%201.20.4%20%2F%20OTP%2029.1.2-purple.svg)](.tool-versions)
[![Release](https://img.shields.io/badge/release-v26.11.18-blue.svg)](docs/jira/v26.11.18/FINISH.md)

**ggen_igniter** is an Elixir library and Mix toolchain that turns an RDF ontology into
projected source files. Its `mix.exs` describes it as "An Elixir bootstrap of ggen's
ontology-to-code pipeline: RDF ontology + SPARQL + template + write-safety, with the fixed
graphlaw query engine (no engine choice)." (`mix.exs`, `description/0`). In practice it
loads a pack (`ontology.ttl` + `gates/*.rq` + `templates/*.eex`), runs SPARQL gates through
a WebAssembly graphlaw engine, renders EEx (or Tera) templates against the query bindings,
writes or marker-splices the result into a consumer project, and records a receipt for
every admitted attempt. When a construct is owned by an upstream Ash or Igniter generator,
the pack renders a composed `Igniter.Mix.Task` that calls `Igniter.compose_task/4` rather
than hand-writing the file (`AGENTS.md`).

---

## Table of Contents

- [Core Principles](#core-principles)
- [System Architecture and Layer Boundaries](#system-architecture-and-layer-boundaries)
- [The Semantic Compilation Pipeline](#the-semantic-compilation-pipeline)
- [Igniter AST Codemods and Doctor](#igniter-ast-codemods-and-doctor)
- [Transactional Reactor and Receipts](#transactional-reactor-and-receipts)
- [Shipped Pack Catalog](#shipped-pack-catalog)
- [Mix Tasks and Aliases](#mix-tasks-and-aliases)
- [Installation and Quickstart](#installation-and-quickstart)
- [Verification Ladder and Standings Ledger](#verification-ladder-and-standings-ledger)
- [Documentation Index](#documentation-index)
- [Repository status](#repository-status)

---

## Core Principles

1. **Ontology as canonical source of truth.** Code is a projection of a semantic domain
   graph (`ontology.ttl`). When the domain model changes, projections reconcile against a
   manifest rather than leaving orphaned files (`GgenIgniter.Manifest`).
2. **Composed manufacture, no handwritten drift.** If an upstream generator (Ash, Igniter)
   owns a semantic construct, packs compose it via `Igniter.compose_task/4`. A hand-written
   product artifact is admitted only when no admitted generator expresses the element, an
   `UNSUPPORTED(generator, element)` row names the gap in the owning ontology, and a row
   appears in `HANDWRITTEN.md` (`HANDWRITTEN.md`; `CLAUDE.md` cites that ledger as an
   attribution source). `AGENTS.md` states the UNSUPPORTED-row rule without naming the ledger.
3. **A receipt for every admitted attempt.** Each run writes an append-only JSONL record
   under `<base_dir>/.ggen_igniter/receipts/` (`GgenIgniter.Receipt`), on success and on
   compensated failure alike (`GgenIgniter.Reactors.ReconcileReactor`).
4. **Clean runtime isolation from Ash.** Ash and its extensions are `only: [:dev, :test]`
   dependencies in `mix.exs`; the runtime deps are `rdf`, `sparql`, `igniter`, `reactor`,
   `toml`, `yaml_elixir`, `rustler`, `jason`, and `wasmex`, plus optional `tesla` and `gno`.

---

## System Architecture and Layer Boundaries

| Layer | Responsibility | Implementation | Status |
|---|---|---|---|
| Semantic kernel | Ontology parsing, SPARQL execution, template rendering, write-safety | `GgenIgniter.Ontology`, `GgenIgniter.Engine.Graphlaw`, `GgenIgniter.Render`, `GgenIgniter.Actuate` | IMPLEMENTED |
| AST codemods (Igniter/Sourceror) | Structural `mix.exs` and config edits for consumer projects | `GgenIgniter.DoctorFixes`, `lib/mix/tasks/ggen_igniter.doctor.ex` | IMPLEMENTED |
| Coordination (Reactor) | Step ordering, admission, verify, compensation | `GgenIgniter.Reactors.ReconcileReactor` | IMPLEMENTED |
| WASM query engine | Fixed SPARQL 1.1 engine, hosted in-process by `wasmex` | `priv/graphlaw_wasm.wasm`, `GgenIgniter.Query.Graphlaw` | IMPLEMENTED |
| Tera renderer | `.tera` templates rendered by a wasm32-wasip1 module | `GgenIgniter.Render.TeraWasm`, `wasm-artifacts/tera_wasm_renderer.wasm` | IMPLEMENTED |
| Ash and Spark generators | Upstream `mix ash.gen.*` composition, dev/test scoped only | composed manufacture task from `ash-manufacture-pack` | IMPLEMENTED (test-scoped) |
| Telemetry | OCEL 2.0 event log emission and sealing | `GgenIgniter.Telemetry.Ocel2Export`, `mix ggen_igniter.ocel.seal` | IMPLEMENTED |

Status words follow the vocabulary in `docs/status.md`. Per-capability evidence lives there,
not in this table.

---

## The Semantic Compilation Pipeline

`Mix.Tasks.GgenIgniter.Sync` always dispatches to `GgenIgniter.Reactors.ReconcileReactor`,
whose steps are observe, load, resolve, manifest admission, SHACL admission, query, render,
admit, actuate, verify, finalize evidence (`lib/ggen_igniter/reactors/reconcile_reactor.ex`):

```
[ pack: ontology.ttl + gates/*.rq + templates/*.eex ]
       |
       v
1. Ontology.load!/1           parses RDF (.ttl/.nt/.nq) into an RDF.Graph
       |
       v
2. Query.run/2 (graphlaw)     executes each SPARQL gate inside the WASM engine
       |
       v
3. Render.render/2            evaluates the EEx template with the query bindings
       |
       v
4. Actuate                    guarded write (write_file!/3) or marker splice (inject_content!/5)
       |
       v
5. Reconcile                  manifest comparison under .ggen_igniter/manifest.json; --on-stale prune
```

### Safety features

- **Write-safety table** (`GgenIgniter.Actuate`): idempotent no-op detection, `unless_exists`,
  `skip_if`, and `--dry-run` previews that distinguish planned writes from planned injections.
- **Destructive evolution tracking:** when an ontology entity disappears, the manifest reports a
  stale projection; `--on-stale prune` deletes it, `preserve` keeps it.
- **Marker-based injections:** `inject: true` templates splice before/after a marker or at
  `at_line:`; ambiguous anchors raise instead of guessing.
- **Frontmatter routing:** a template's `---` header can carry `to`, `for_each`, `unless_exists`,
  `skip_if`, `inject`, and inline `sparql` queries (`GgenIgniter.Frontmatter`).

---

## Igniter AST Codemods and Doctor

```bash
# Run diagnostics against the current project
mix ggen_igniter.doctor

# Apply the fixes the doctor knows how to make for real
mix ggen_igniter.doctor --fix

# Diagnostics for one pack
mix ggen_igniter.doctor --pack ash-manufacture-pack
```

`mix ggen_igniter.doctor` runs a fixed checklist: Elixir/OTP version, required deps loaded,
consumer `igniter`/`sourceror` `:only` restrictions, `config :dcatr, env:` when `:gno` is in
the tree, Ash domain registration, pack shape (ontology parses, gates exist, templates
exist, every gate parses as SPARQL), git cleanliness, NIF build freshness, and a live
graphlaw smoke test (`lib/mix/tasks/ggen_igniter.doctor.ex`).

`GgenIgniter.DoctorFixes` applies each `--fix` as data: a `%Rule{name, predicate, transform,
verify}` over a `project_dir`. Transforms are structural `Sourceror.Zipper` edits of the
consumer's `mix.exs`/`config/config.exs`, not regex splices. The shipped rules cover
dependency `:only` relaxation, `dcatr` env config, `ash_domains` registration, and a
`version_policy` check that `mix.exs` `version:` matches the top `CHANGELOG.md` heading.

---

## Transactional Reactor and Receipts

`mix ggen_igniter.sync` always runs `GgenIgniter.Reactors.ReconcileReactor` (a plain
`use Reactor`, not `Ash.Reactor`). The `use_reactor` config flag is read only by
`GgenIgniter.Controller`, a GenServer that otherwise calls the bounded
`GgenIgniter.Reconcile.run/1` spine:

```elixir
# Controller only; does not gate mix ggen_igniter.sync
config :ggen_igniter, use_reactor: true
```

- **Compensation:** if a step after actuation fails (for example the verify step), reverse
  compensation handlers restore the working tree while keeping the error telemetry
  (`docs/architecture/adr/ADR-007-compensation-restores-state-preserves-evidence.md`).
- **Receipts:** every admitted attempt appends one JSON line to
  `<base_dir>/.ggen_igniter/receipts/<yyyy-mm-dd>.jsonl`; `mix ggen_igniter.replay` replays a
  receipt and reports real drift.
- **Refusals:** typed refusal codes are enumerated in `priv/schema/refusals.schema.json`;
  the fleet receipt schema is `priv/schema/fleet-receipt.v2.json`.

---

## Shipped Pack Catalog

Re-derived from HEAD: **27** directories under `priv/ggen/` carry an `ontology.ttl`
(`git ls-tree -r --name-only HEAD | grep -E '^priv/ggen/[^/]+/ontology.ttl$' | wc -l`).
**11** `priv/ggen/` directories carry a `pack.toml`, 10 of them among those 27 ontology dirs
(`git ls-tree -r --name-only HEAD | grep -E '^priv/ggen/[^/]+/pack.toml$' | wc -l`); the
eleventh is `brand-theme-pack`, whose `pack.toml` has no sibling `ontology.ttl`.
`doctrine-canonical-source/` is contract-only, not a pack. `mix ggen_igniter.packs` lists the
discoverable set with name, version, ontology, gates, templates, and whether it ships in the
Hex package. Full inventory: [`docs/reference/cli/packs.md`](docs/reference/cli/packs.md).

Representative packs:

| Pack | Purpose |
|---|---|
| `ash-manufacture-pack` | Renders one composed `Igniter.Mix.Task` from 13 gates and `templates/manufacture.ex.eex`; the only ash-named pack that ships in the Hex package (`mix.exs` `shipped_packs/0`) |
| `semantic-jira-pack` | Work-order and standing projection (`sj:` vocabulary); drives the `mix semantic_jira.*` tasks |
| `process-discovery-pack` | Inductive-miner DFG and token-replay conformance templates |
| `ocel2-ekg-pack` | OCEL 2.0 event knowledge graph extraction |
| `doctrine-hddl-pack` | Strategic-doctrine graph to HDDL and FOND projections (`GgenIgniter.DoctrineAdmission.HddlProjection`) |
| `chicago-fault-injection-pack` | Partition and kill fault-injection test suites for BEAM topologies |
| `receipted-extension-pack`, `igniter-task-pack`, `state-machine-pack` | Spark/Igniter extension and task surfaces |

---

## Mix Tasks and Aliases

Each task is an `Igniter.Mix.Task` or `Mix.Task` module under `lib/mix/tasks/`: 34
`ggen_igniter.*` and 12 `semantic_jira.*` modules at HEAD
(`git ls-tree -r --name-only HEAD lib/mix/tasks | grep -c 'ggen_igniter\..*\.ex$'`, same for
`semantic_jira\.`). Flags are declared in each module's `info/2` schema.

```bash
# Sync a pack into the current project (--dry-run previews; a multi-template pack needs --pack NAME:STEM)
mix ggen_igniter.sync --pack ash-manufacture-pack --out lib/generated/manufacture.ex
mix ggen_igniter.sync --pack-dir priv/ggen/semantic-jira-pack --dry-run

# Explicit ontology / query / template form
mix ggen_igniter.sync --ontology spec.ttl --query spec=rows.rq --template out.ex.eex --out lib/generated.ex

# Health checks and fixes
mix ggen_igniter.doctor
mix ggen_igniter.doctor --fix

# Pack inventory, verification, receipts, telemetry seal
mix ggen_igniter.packs
mix ggen_igniter.verify --pack NAME
mix ggen_igniter.replay
mix ggen_igniter.ocel.seal

# Semantic Jira loop
mix semantic_jira.bootstrap
mix semantic_jira.admit_candidates
mix semantic_jira.frontier
mix semantic_jira.execute
mix semantic_jira.reconcile
```

Mix aliases (`mix.exs` `aliases/0`):

| Alias | Expands to |
|---|---|
| `mix e2e` | `run test/e2e/run_e2e.exs` |
| `mix test.fast` | `test` (`:integration` excluded by `test/test_helper.exs`) |
| `mix test.full` | `test --include integration` |
| `mix test.shard` | `test --include integration` (run with `MIX_TEST_PARTITION`) |
| `mix review.eval` | `ggen_igniter.review_eval.run` then `ggen_igniter.review_eval.gate` |
| `mix sleep.gate` | `ggen_igniter.sleep_gate` |

The root `Justfile` imports `justfile.d/10-sjira.just` (its only module besides `default`),
which defines the sjira-loop recipe family: `sjira-loop` (mode defaults to `dry-run`) and
`sjira-loop live`; both exec `scripts/sjira/autonomic_loop.sh`. The siblings
`sjira-loop-dry`, `sjira-loop-live`, `sjira-loop-live-sandbox`, `sjira-loop-evidence`, and
`sjira-loop-help` are defined in the same file (lines 29, 34, 39, 52, 59).
---

## Installation and Quickstart

Toolchain pinned in `.tool-versions`: Elixir 1.20.4 on OTP 29.1.2 (`mix.exs` requires
`~> 1.17`). The `native/ggen_graph_nif` crate is built through `rustler`, so a Rust toolchain
is needed to compile; `mix ggen_igniter.doctor` reports whether the NIF is fresh.

Add `ggen_igniter` to your `mix.exs` dependencies:

```elixir
def deps do
  [
    {:ggen_igniter, "~> 26.11"}
  ]
end
```

Then fetch, compile, and run the doctor:

```bash
mix deps.get
mix compile
```

To sync a pack into your project:

```bash
mix ggen_igniter.sync --pack ash-manufacture-pack --out lib/<app>/manufacture.ex
```

Note on Hex: `docs/jira/v26.11.18/FINISH.md` records that v26.11.18 was not published and the
last local tarball was `ggen_igniter-26.11.10.tar`. Check hex.pm for the version actually
available before pinning.

To work on this repository itself:

```bash
mix deps.get
mix compile --warnings-as-errors
mix test            # fast lane (the test.full alias also runs :integration suites)
mix e2e             # test/e2e/run_e2e.exs
just --list         # only the sjira-loop family of recipes is defined at HEAD (justfile.d/10-sjira.just)
```

---

## Verification Ladder and Standings Ledger

The numbers in this section are quoted from `docs/jira/v26.11.18/FINISH.md` (dated
2026-11-18). They were not re-measured for this README; re-run before relying on them.

```
+-----------------------------------------------------------+
|  Verification ladder (v26.11.18 finish slice)             |
+-----------------------------------------------------------+
|  Full suite .... 1994 passed, 5 skipped, 0 failed, exit 0 |
|  Compile ....... mix compile --warnings-as-errors, exit 0   |
|  Version ........ mix.exs + CHANGELOG = 26.11.18           |
|  Hex fence ...... 26.11.18 not published (local tar only) |
|  Idempotency .... last certified at v26.11.10; re-run     |
+-----------------------------------------------------------+
```

| Standing | Result | Proof mechanism |
|---|---|---|
| `VERSION_CONTRACT_ALIVE` | `true` | CalVer `26.11.18` in `mix.exs` `version:` and `source_ref: "v26.11.18"`; CHANGELOG `## v26.11.18`. |
| `COMPILATION_ALIVE` | `true` | `mix compile --warnings-as-errors` exit 0 (2026-11-18 finish slice). |
| `TEST_SUITE_ALIVE` | `true` | `mix test` 1994 passed, 5 skipped, 0 failed (2026-11-18). |
| `ASH_MANUFACTURE_ALIVE` | `true` (by design) | Composed upstream path; handwritten Ash refused outside allowlisted fixtures. |
| `IDEMPOTENCY_ALIVE` | `UNVERIFIED (this pass)` | Last certified under the ash-manufacture ladder; re-run before release. |
| `HEX_PACKAGE_ALIVE` | `false` for `26.11.18` | Local evidence is `ggen_igniter-26.11.10.tar` only; publish is an open operator decision. |

The idempotency rung is disputed inside the tree: `FINISH.md` and the HEAD `README.md`
softened it to UNVERIFIED / last measured at v26.11.10, but `docs/status.md` line 199 still
records `IDEMPOTENCY_ALIVE` as **ALIVE** (Passed) with a byte-identical two-run tree, and
that file was last changed 2026-12-05 (`git log -1 --format=%cI -- docs/status.md`).
Treat the rung as unverified until the gate is re-run.

Open operator decisions (Controller `use_reactor` default, Hex publish, remaining
`String.to_atom` sites, lock TOCTOU) are listed in
[`docs/jira/v26.11.18/FINISH.md`](docs/jira/v26.11.18/FINISH.md).

---

## Documentation Index

- **Start here:** [`docs/README.md`](docs/README.md), [`docs/index.md`](docs/index.md),
  [`docs/glossary.md`](docs/glossary.md), [`docs/status.md`](docs/status.md).
- **Architecture:** [`docs/architecture/overview.md`](docs/architecture/overview.md),
  [`docs/architecture/control-plane.md`](docs/architecture/control-plane.md),
  [`docs/architecture/adr/README.md`](docs/architecture/adr/README.md),
  [`docs/contributing/architecture-rules.md`](docs/contributing/architecture-rules.md),
  [`docs/operations/runtime.md`](docs/operations/runtime.md).
- **Selected ADRs:**
  - [ADR-002](docs/architecture/adr/ADR-002-igniter-structured-elixir-mutation.md): Igniter AST mutation
  - [ADR-004](docs/architecture/adr/ADR-004-ash-optional-integration.md): Ash optional integration
  - [ADR-007](docs/architecture/adr/ADR-007-compensation-restores-state-preserves-evidence.md): compensation
- **CLI reference:** [`docs/reference/cli/`](docs/reference/cli) (`packs.md`, `doctor.md`).
- **Evidence:** [`docs/reference/evidence/ocel.md`](docs/reference/evidence/ocel.md).
- **Release records:** [`docs/jira/v26.11.18/FINISH.md`](docs/jira/v26.11.18/FINISH.md),
  [`docs/jira/v26.11.10/00-OVERVIEW.md`](docs/jira/v26.11.10/00-OVERVIEW.md),
  [review lenses 05-09](docs/jira/v26.11.10/),
  [Hex publication runbook](docs/jira/v26.11.10/10-HEX-PACKAGING-AND-PUBLICATION-RUNBOOK.md).
- **Archives:** [`docs/archive/jira/`](docs/archive/jira/) holds campaign ledgers v26.9.1 through v26.10.8.
- **Agent doctrine:** [`AGENTS.md`](AGENTS.md), [`HANDWRITTEN.md`](HANDWRITTEN.md), [`usage-rules.md`](usage-rules.md).

---

## License

`ggen_igniter` is released under the MIT License. See [LICENSE](LICENSE) for details.

## Repository status

| Item | Value | Command (run 2026-12-08) |
|---|---|---|
| As-of commit | `1653683` | `git -C /Users/sac/ggen_igniter rev-parse --short HEAD` |
| Branch | `main` | `git -C /Users/sac/ggen_igniter rev-parse --abbrev-ref HEAD` |
| Primary language | Elixir (`.ex` 60428 + `.exs` 75109 lines; next `.ttl` 13591, `.eex` 10009) | per extension: `git ls-tree -r --name-only HEAD \| grep -E "\.ext$" \| xargs -I{} git show HEAD:{} \| wc -l` |
| Non-test source lines | 59131 (`.ex`/`.exs` outside `test/`, `deps/`, `_build/`; 242 of the files are under `lib/`) | `git ls-tree -r --name-only HEAD \| grep -E '\.(ex\|exs)$' \| grep -vE '^(test\|deps\|_build)/' \| xargs -I{} git show HEAD:{} \| wc -l` |
| Last commit | 2026-12-05T22:11:54-08:00 | `git -C /Users/sac/ggen_igniter log -1 --format=%cI` |
| Status | active | commit within the last 30 days |
| Evidence | 55 commits in the 30 days before 2026-12-08 | `git -C /Users/sac/ggen_igniter log --since='30 days ago' --format=%h \| wc -l` |
