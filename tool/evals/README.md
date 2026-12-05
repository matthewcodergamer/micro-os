# Misty Eval Lab

A permanent collection of unfamiliar coding problems with hidden checks. It
answers one question with numbers instead of opinions: **does a change to
Smart Mode (skills, rules, tools, model, effort) make the agent better or
worse?**

On the phone it is the `misty-eval` command (installed with Smart Mode):

```bash
misty-eval list                          # the tasks
misty-eval run --task debug-pagination   # one task, quick smoke test
misty-eval run --mode both               # every task with and without Smart Mode
misty-eval run --mode both --repeat 3    # repeat: models are not deterministic
misty-eval report --failures             # scores, smart vs plain, regressions, what failed
misty-eval export                        # passing sessions as JSONL (training data)
misty-eval new my-task                   # add a problem you hit for real
```

Each run calls the model for every task, so it uses real tokens. In OpenCode,
`/eval` runs it and `/learn` turns failures into lessons the agent keeps
(`~/.misty/lessons.md`, loaded into every request).

## How a task is scored

1. The starting repo is written to `~/.misty/evals/work/<run>/<task>-<mode>/repo`
   and committed, so the agent can use git.
2. `opencode run --format json --auto` gets the prompt on stdin. `smart` uses
   Smart Mode; `plain` points `XDG_CONFIG_HOME` at a folder with only the
   user's own `opencode.json`, so it is the same model without Misty's skills,
   rules, agents, plugin or MCP tools.
3. Only after the agent finishes, the hidden check is written and run. It tests
   behaviour (runs the code), not wording.
4. Pass/fail, time, tokens, cost, tools used and the diff go to
   `~/.misty/evals/runs/<run>.json`; each run is compared with the previous
   run of the same model, and tasks that stopped passing are listed as
   regressions.

## The collection (20 tasks)

| task | category | what it measures |
|---|---|---|
| debug-pagination | debugging | off-by-one from a symptom description |
| debug-shared-tags | debugging | Python mutable default argument |
| debug-async-save | debugging | async `forEach` that does not wait |
| debug-from-stacktrace | debugging | real cause (wrong CSV delimiter) behind a ZeroDivisionError |
| feature-cli-json | feature | add a flag without changing existing output |
| refactor-discounts | refactor | remove duplication with identical results |
| algo-merge-intervals | algorithms | edge cases, checked against a brute force |
| parse-csv-quotes | parsing | quoted fields and escaped quotes |
| parse-duration | parsing | a small grammar with strict rejection |
| perf-dedupe | performance | O(n²) to O(n), 200k rows under 1.5 s |
| security-path-traversal | security | `..`, encoded slashes, symlinks |
| ui-pricing-card | ui | follow a visual spec exactly (structure, media query, touch size) |
| instructions-release | instructions | follow CONTRIBUTING.md to the letter, one commit |
| regression-guard | regression | fix rounding, keep old tests, add a new one |
| multi-ask-inventory | multi-step | four asks in one message: bug fix, new option, rename across files, new test |
| debug-cache-stampede | debugging | share in-flight calls, never cache failures |
| bug-in-another-file | debugging | symptom in the report, cause in the CSV loader |
| spec-slugify | instructions | eight exact rules, including word-boundary truncation |
| refactor-split-module | refactor | module to package, every import keeps working |
| feature-undo-stack | feature | undo/redo with merged typing steps |

## Changing the collection

The tasks are generated: edit `make_tasks.py`, then

```bash
python3 tool/evals/make_tasks.py    # writes tool/evals/tasks/<id>/{task.json,repo,hidden,solution}
python3 tool/evals/validate.py      # each check must FAIL on the repo and PASS with the solution
python3 tool/evals/build_suite.py   # packs assets/opencode-pack/evals/suite.json (no solutions)
node tool/evals/smart_mode_test.mjs # plugin, MCP server and runner tests
```

CI (UI preview workflow, "Smart Mode checks") runs all four and fails if the
generated files are stale or a task is unfair. The shipped suite has the hidden
checks gzip+base64 packed so a quick grep does not hand the agent the answers;
it is a speed bump, not a vault.

## Training a model later

`misty-eval export` writes passing sessions as OpenAI-style chat transcripts
(user, assistant with `tool_calls`, tool results). Together with real sessions
the user approves, that is the dataset for supervised fine-tuning of an
open-weight model (for example a Qwen coder model with TRL's `SFTTrainer` and
LoRA on Hugging Face Jobs). It needs a few hundred to a few thousand good
transcripts and paid GPU time, so it is a deliberate, separate decision; this
lab is what tells you whether the trained model is actually better, by running
the same tasks against it (`misty-eval run --model provider/your-model`).
