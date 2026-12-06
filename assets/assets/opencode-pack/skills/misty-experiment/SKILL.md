---
name: misty-experiment
description: Use when the best approach is unknown and can be tested - several libraries, algorithms, settings or fixes to compare, a performance question, "will X work here?", or research that needs real evidence. Runs small, measured experiments instead of arguing from memory.
license: MIT
---

# Experiments beat opinions

## 1. Question and hypothesis
Write one line each: the question ("which JSON parser is fastest for our 50 MB files on the phone?"), the candidates, the metric and the decision rule ("pick the fastest unless it adds >5 MB").

## 2. Smallest test that answers it
- Work in a scratch folder (`mkdir -p /tmp/exp-<name>`) so the project stays clean.
- Use realistic input (a real file, the real device, the real data size). Toy inputs give toy answers.
- Same conditions for every candidate; run each 3+ times; record the median and the spread.
- Time-box it (say 20 minutes). If it is not answered by then, report what you learned and what would settle it.

## 3. Keep a log
Append to `.misty/experiments.md`:
```
## 2026-11-30 JSON parser for exports
candidates: JSON.parse, simdjson-node, stream-json
result: JSON.parse 1.9 s, simdjson 0.8 s (+4 MB), stream-json 3.1 s (low memory)
decision: simdjson for import, stream-json for >200 MB files
```
Save the decision with `misty_remember` (kind `decision`) and failed paths with kind `failed`, so nobody retries them.

## 4. Apply and verify
Bring only the winner into the project, with a test. Report the numbers and how they were measured.
