# AGENT.md — psake Development Guide

> **Keep this file up to date.** When adding new features, exported functions, configuration options, or changing architectural patterns, update the relevant sections of this document.

## What is psake?

psake (pronounced "sah-keh") is a build automation tool written in PowerShell. It uses PowerShell syntax instead of XML, inspired by Ruby's Rake. The module is published to the PowerShell Gallery, Chocolatey, and NuGet.

- **Current version:** 5.0.0
- **Minimum PowerShell version:** 5.1
- **License:** MIT

## psake Organization Ecosystem

### [psake/psake](https://github.com/psake/psake) (this repo)

The core module. Contains the build engine, exported functions, task/property system, and all tests.

### [psake/docs](https://github.com/psake/docs)

The documentation website (psake.dev). Contains the MkDocs site **and a copy of the generated cmdlet reference docs from this repo**. When you update comment-based help on exported functions here, the markdown help must be regenerated (`./build.ps1 -Task CreateMarkdownHelp`) and the output copied to the docs repo. The two repos are not automatically synced — docs must be updated manually after changes.

### [psake/psake-contrib](https://github.com/psake/psake-contrib)

Community-contributed scripts, helper functions, and modules that extend psake. These are separate from the core module and are not required for psake to function.

### [psake/graphics](https://github.com/psake/graphics)

Logo assets and branding materials for psake.

## Repository Structure

```
psake/
├── src/                        # Module source code
│   ├── psake.psm1              # Module loader — dot-sources everything, initializes $psake
│   ├── psake.psd1              # Module manifest
│   ├── psake-config.ps1        # Configuration defaults template
│   ├── classes/
│   │   ├── PsakeTask.ps1       # Task class with Inputs/Outputs/Cached properties
│   │   ├── PsakeBuildPlan.ps1  # Compile-phase build plan
│   │   └── PsakeBuildResult.ps1 # Structured build result
│   ├── enums/OutputTypes.ps1   # Output type and format enumerations
│   ├── public/                 # Exported functions (see below)
│   ├── private/                # Internal helper functions
│   └── en-US/, es-US/          # Localization data files
├── build.ps1                   # Repo build script (uses Invoke-Step, NOT psake itself)
├── requirements.psd1           # PSDepend build dependencies
├── tests/                      # Pester unit tests
├── specs/                      # Integration test build scripts (70+ scenarios)
├── examples/                   # Example build scripts for users
├── docs/                       # Local docs (also see psake/docs repo)
├── l10n/                       # YAML localization source files
├── tabexpansion/               # PowerShell tab completion
└── .github/workflows/          # CI (GitHub Actions) — tests on Windows, Ubuntu, macOS
```

## Exported Functions

| Function | Purpose |
|---|---|
| `Invoke-psake` | Main entry point — runs a build script (two-phase compile/run) |
| `Invoke-Task` | Execute a task by name from within another task |
| `Get-PSakeScriptTasks` | Introspect tasks defined in a build script |
| `Get-PsakeBuildPlan` | Compile a build file and return the plan without executing (testability API) |
| `Test-PsakeTask` | Run a single task in isolation without dependencies (testability API) |
| `Task` | Define a build task (supports both legacy and declarative hashtable syntax) |
| `Properties` | Define shared variables (supports both scriptblock and hashtable syntax) |
| `Include` | Dot-source an external file into build scope |
| `FormatTaskName` | Customize the task execution header |
| `TaskSetup` / `TaskTearDown` | Hooks that run before/after each task |
| `BuildSetup` / `BuildTearDown` | Hooks that run once at build start/end |
| `Framework` | Select a .NET Framework version (4.0+) |
| `Assert` | Throw if a condition is false |
| `Exec` | Run an external command and assert success |
| `Version` | Declare the required psake version for the build script |
| `Clear-PsakeCache` | Clear the local file-based task cache |

The module also exports the `$psake` global variable (a hashtable with build state).

## v5 Architecture: Two-Phase Compile/Run Model

psake v5 uses a two-phase model inspired by Pester v5's Discovery/Run pattern:

### Compile Phase

1. `Invoke-psake` calls `Invoke-InBuildFileScope`, which **dot-sources** the build file
2. The build file's `Task`, `Properties`, `Include`, `Version` calls register definitions into the context
3. `Compile-BuildPlan` validates the dependency graph via topological sort
4. Circular dependencies and missing task references are detected **before** any task executes
5. Input hashes are computed for cacheable tasks
6. Returns a `PsakeBuildPlan` object

### Run Phase

1. `Invoke-BuildPlan` executes tasks in the pre-computed order
2. For each task: check cache → check precondition → run setup → execute action → run teardown → update cache
3. Returns a `PsakeBuildResult` with structured per-task results

### Declarative Task Syntax (v5)

```powershell
Task 'Build' @{
    DependsOn = 'Clean'
    Inputs    = 'src/**/*.cs'
    Outputs   = 'bin/**/*.dll'
    Action    = { dotnet build }
}
```

The legacy syntax `Task 'Build' -Depends 'Clean' -Action { dotnet build }` continues to work.

### Local File-Based Caching

Tasks with `Inputs` and `Outputs` are content-addressed cached in `.psake/cache/`. A task is skipped when its input hash matches the cached hash and output files exist.

### Structured Output

`Invoke-psake` returns a `PsakeBuildResult` object with `Success`, `Duration`, `Tasks` (per-task results), and `ErrorMessage`. Use `-OutputFormat JSON` for CI integration.

## Critical Architecture: Script Scope Execution

**This is the single most important thing to understand about psake's internals.**

### How it works

All task code, property blocks, and included files run in **the same script scope** — the scope of `Invoke-InBuildFileScope`. The chain is:

1. `Invoke-psake` calls `Invoke-InBuildFileScope`, which **dot-sources** the build file (`. $psake.build_script_file.FullName`)
2. The build file's `Task`, `Properties`, `Include`, etc. calls register definitions into the context
3. `Properties` blocks are **popped off a stack and dot-sourced** (`. $propertyBlock`) into the execution scope
4. `Include` files are **dot-sourced** (`. $includeFilename`) after the build file loads
5. Tasks execute their `Action` scriptblocks via `& $task.Action` in that same scope

### Ramifications

**Variables leak between tasks.** Because all tasks share the same scope, a variable set in one task is visible in later tasks. This is by design — it allows `Properties` blocks to define shared state.

**Parameters vs Properties have different injection timing:**

- `-Parameters` are injected **before** `Properties` blocks run (so Properties can reference them)
- `-Properties` are injected **after** `Properties` blocks run (so they override Properties values)

**Nested builds get their own context.** `Invoke-psake` pushes a new context onto `$psake.Context` (a `Stack`), so nested builds have isolated task registrations and state.

## Build & Test

The repo dogfoods psake: `build.ps1` is a thin bootstrapper that
installs the **published** psake 4.9.1 from PSGallery, then calls
`Invoke-psake` on `psakefile.ps1`. The dev module (5.0.0) is what
gets built and tested.

**Bootstrapping caveat:** Tasks that import the dev module (Pester,
CreateMarkdownHelp) run in a **child process** to avoid clobbering
the orchestrating psake's `$psake` state variable.

```powershell
# Bootstrap dependencies and run tests (what CI does)
./build.ps1 -Task Test -Bootstrap

# Run just Pester tests (after bootstrap)
./build.ps1 -Task Pester

# Run PSScriptAnalyzer
./build.ps1 -Task Analyze

# Build the module to output/
./build.ps1 -Task Build

# Show available tasks
./build.ps1 -Docs

# Publish to the PowerShell Gallery. `Publish` is the name the shared
# psake/.github PublishModule.yml workflow calls; it runs PublishPSGallery.
./build.ps1 -Task Publish -Bootstrap
```

**Dependencies** (installed by `-Bootstrap` via PSDepend):

- psake 4.9.1 (build orchestration)
- Pester 6.2.0
- PSScriptAnalyzer 1.25.0
- PlatyPS 0.14.1
- BuildHelpers 2.0.16

**CI** runs on GitHub Actions across Windows, Ubuntu, and macOS
with `./build.ps1 -Task Test -Bootstrap`.

## Publishing Prereleases

PowerShell Gallery's `Prerelease` field is **not** a SemVer prerelease identifier: it accepts only alphanumeric characters, with an optional leading hyphen. Use `beta1` (or `-beta1`), not `beta.1`; dots cause publishing to fail.

## Testing

- **Unit tests** are in `tests/` and use Pester 6. They validate the manifest, help content, code quality, and v5 features (compile phase, declarative syntax, structured output, testability APIs).
- **Integration tests** are in `specs/`. Each `.ps1` file is a standalone psake build script that exercises a specific feature. The test runner in `tests/integration/spec.tests.ps1` invokes each spec file with `Invoke-psake` and checks for success/failure.
- When adding a new feature, add both a spec file demonstrating the feature and any necessary Pester tests.

## Localization

Localized strings live in `l10n/*.yml` (YAML source of truth). The build task `ConvertFromLocalizationYaml` converts these to:

- `src/<locale>/Messages.psd1` files
- An inline `data msgs { ... }` block in `src/psake.psm1` (workaround for a PowerShell bug)

When adding or modifying error/warning messages, edit the YAML files and run the conversion task — do not edit the generated `.psd1` or inline data block directly.

## Configuration System

psake configuration is layered:

1. **Defaults** — hardcoded in `psake.psm1` (`$psake.ConfigDefault`)
2. **Module-level** — `psake-config.ps1` next to `psake.psm1`
3. **Build-level** — `psake-config.ps1` next to the build script (highest priority)

Key configuration options: `buildFileName`, `framework`, `taskNameFormat`, `verboseError`, `coloredOutput`, `modules`, `moduleScope`, `outputHandler`, `outputHandlers`.

## Output Routing — Patterns and Pitfalls

This section records the trade-offs discovered while fixing ANSI/TTY regressions (issues #370, #372). Read this before touching any code path that calls task actions, `Invoke-BuildPlan`, or `Exec`.

### The ANSI/TTY Problem

External processes (e.g. `dotnet run`, tools using Spectre.Console, Terraform) check whether stdout is connected to a real terminal. When the OS reports that stdout is a **pipe** (not a TTY), these tools disable ANSI color output and emit plain text.

PowerShell creates an OS-level pipe whenever you use the `|` operator **or any capturing expression** around a function call that contains external commands. That means:

```powershell
& $task.Action | Out-Host                        # stdout is a PIPE → ANSI broken
& $task.Action 2>&1 | ForEach-Object { $_ }     # stdout is a PIPE → ANSI broken
$x = @(Invoke-BuildPlan ...)                     # also a PIPE → ANSI broken (confirmed empirically)
$x = SomeFunctionThatCallsExternalCmd            # also a PIPE → ANSI broken
```

The only safe pattern is a **completely standalone call** with no capturing context anywhere in the call chain:

```powershell
& $task.Action                     # stdout goes directly to host → ANSI works ✓
Invoke-BuildPlan @splat            # standalone, no assignment → ANSI works ✓
```

**Rule:** Never put any capturing expression (`|`, `$x = @(func)`, `$x = func`) around a call path that executes external commands, if ANSI output matters.

---

### Approaches Considered for Task Action Output Routing

#### Option A — `& $task.Action | Out-Host` (v5.0.1, discarded)

Used in psake 5.0.1 to fix issue #370 (pipeline pollution). Breaks ANSI for all external commands in tasks.

#### Option B — `& $task.Action *> $null` (suppress mode)

JSON/Quiet mode redirects all PowerShell output streams from every build lifecycle scriptblock: property blocks, initialization, build setup/teardown, task setup/teardown, pre/post actions, and task actions. Use `*> $null`, not `$null = & $scriptBlock`; the latter discards only the success stream and leaks host, warning, information, verbose, and debug output.

`*>` redirects streams 1–6 and is available in PowerShell 5.1. `Write-Progress` is not redirectable and is outside this invariant. ANSI output is irrelevant in suppress mode.

#### Option C — `[ref]$Result` out-parameter on `Invoke-BuildPlan` (discarded)

Attempted as a way to let `Invoke-BuildPlan` return its `PsakeBuildResult` without going through the success stream. Fails because **nested `Invoke-psake` calls inside task actions** still emit `PsakeBuildResult` objects that flow up through `& $task.Action` → `Invoke-BuildPlan`'s success stream → `Invoke-InBuildFileScope` → outer `Invoke-psake`, producing an array even with the ref approach.

#### Option D — `$allOutput = @(Invoke-BuildPlan ...)` + filter (discarded)

Attempted: collect everything `Invoke-BuildPlan` emits, split by type, route non-results to `Out-Host`.

**Rejected because:** `$x = @(func)` creates OS-level pipes for ALL external commands inside `func`, even though there is no explicit `|`. Assignment-collection in PowerShell captures external command stdout through an OS pipe. Confirmed by checking `Console.IsOutputRedirected` inside a dotnet process — it sees `True` when called from inside `@(...)`, meaning ANSI is broken. This was the approach that shipped in v5.0.2 and is being replaced.

#### Option E — Standalone call + module-level variable + context-level emission (current)

`Invoke-BuildPlan` never emits to its success stream. Result is communicated via `$script:buildResultOut` (set in `finally`). `Invoke-psake` only emits `$buildResult` to callers when at root level (`$psake.Context.Count -eq 0`):

```powershell
# Invoke-BuildPlan.ps1 — finally block:
$script:buildResultOut = $buildResult   # no return

# Invoke-psake.ps1 — call site:
Invoke-BuildPlan @invokeBuildPlanSplat  # standalone — no @(), no assignment
$buildResult = $script:buildResultOut

# Invoke-psake.ps1 — output section:
if ($psake.Context.Count -eq 0) {
    return $buildResult   # only at root level
}
```

Key points:
- No capturing expression around `Invoke-BuildPlan` → external commands see TTY → ANSI works.
- `$script:buildResultOut` set in `finally` is available even when exceptions are thrown.
- Nested `Invoke-psake` calls don't emit `PsakeBuildResult` (context count > 0), preventing pollution of the outer return value.
- Task `Write-Output` flows naturally to the console through the PS success stream.

---

### Exec / Execute.ps1 — Non-Suppress Mode

The original `Exec` implementation used:

```powershell
& $Cmd 2>&1 | ForEach-Object { ... }
```

This creates an OS pipe for stdout, breaking ANSI. Fix: in non-suppress mode, redirect only stderr to a temp file and let stdout flow directly to the console:

```powershell
$stderrPath = [System.IO.Path]::GetTempFileName()
try {
    & $Cmd 2>$stderrPath     # stdout → TTY/console (ANSI preserved)
} finally {
    $stderrContent = Get-Content $stderrPath -Raw -ErrorAction SilentlyContinue
    Remove-Item $stderrPath -ErrorAction SilentlyContinue
}
```

In **suppress mode** (JSON/Quiet), the original `2>&1 | ForEach-Object` is kept because capturing stdout is intentional — it should appear in error messages since it was never shown on the console.

---

### Summary Table

| Context | Code pattern | ANSI works? | Notes |
|---------|-------------|-------------|-------|
| Non-suppress task action | `& $task.Action` | ✅ | Direct to host |
| Suppress lifecycle scriptblock | `& $scriptBlock *> $null` | N/A | All redirectable streams discarded |
| `Invoke-BuildPlan` result | `Invoke-BuildPlan ...` standalone | ✅ | No capturing context, result via module var |
| Exec non-suppress | `& $Cmd 2>$tempFile` | ✅ | stderr captured, stdout direct |
| Exec suppress | `& $Cmd 2>&1 \| ForEach-Object` | N/A | Full capture intentional |
| `& $thing \| Out-Host` | — | ❌ | Creates OS pipe for stdout |
| `& $thing 2>&1 \| ForEach-Object` | — | ❌ | Creates OS pipe for stdout |

## Conventions

- Public functions go in `src/public/`, private functions in `src/private/`
- One function per file, filename matches function name
- Use comment-based help (`.SYNOPSIS`, `.DESCRIPTION`, `.PARAMETER`, `.EXAMPLE`) on all public functions
- Follow existing PowerShell style: `PascalCase` for function names, `camelCase` for local variables
- All exported functions must be listed in `psake.psd1` `FunctionsToExport`
- The module loader (`psake.psm1`) auto-discovers files via `Get-ChildItem` — no manual imports needed for new function files

## Keeping This Document Current

When you make changes to psake, update this file:

- **New exported function?** Add it to the Exported Functions table and update the description
- **New configuration option?** Document it in the Configuration System section
- **Changed scope/execution model?** Update the Script Scope Execution section
- **New build task?** Update Build & Test section
- **New repo in the org?** Add it to the Ecosystem section
- **New test pattern?** Document it in the Testing section
