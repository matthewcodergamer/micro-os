---
name: misty-performance
description: Use when something is slow, laggy, janky, uses too much memory or battery, or must start or open faster. A measure-first method - baseline, profile, fix the biggest cost, prove the gain with numbers - for apps, scripts, builds, web pages and services, including low-RAM phones.
license: MIT
---

# Make it fast, with numbers

Guessing at performance wastes time: the slow part is rarely where it looks. Measure, change one thing, measure again.

## 1. Define the number
- Pick the user-visible metric: time to first screen, time until an app opens, frames per second while scrolling, request latency, peak memory, build time.
- Write the target ("opens in under 1 s on the phone") and how you measure it, then take a **baseline** (run it 3 times, note the median).

## 2. Find where the time goes
- Shell/CLI: `time cmd`, `hyperfine 'cmd'` if installed, `strace -c -f cmd` (syscall cost), `/usr/bin/time -v` (peak RSS).
- Node: `node --cpu-prof app.js` then read the top frames; `--trace-gc` for GC pauses; `clinic` if available.
- Python: `python3 -m cProfile -s cumtime script.py | head -40`; `tracemalloc` for memory.
- Flutter: profile mode, `flutter run --profile`, DevTools timeline; look for rebuilds of large subtrees, layout passes, image decoding on the UI thread, `saveLayer`/blur/opacity layers; `debugProfileBuildsEnabled`.
- Web: Lighthouse (`npx lighthouse URL --only-categories=performance`), Playwright tracing, the Network panel for big or blocking files.
- Startup: log timestamps at each stage, or `strace -r`/`-tt` to see waits (network, disk, sleeps, retries).
- Also check what runs that should not: network calls on startup, update checks, installs, polling loops, logging at debug level.

## 3. Fix the biggest cost first
Typical wins, roughly in order of payoff:
1. Do less: skip work nobody sees (lazy-load, defer until needed, cache results, remove duplicate work).
2. Do it once: precompute at build/install time instead of every start (prebuilt assets, preinstalled dependencies, warm caches).
3. Better algorithm or data structure (O(n²) list scans → Set/Map lookups; batch I/O).
4. Do it in parallel or off the critical path (background thread/isolate/worker, but show progress).
5. Make it feel fast: show the UI immediately with a placeholder, then fill in.
Change one thing at a time, so you know what helped.

## 4. Prove it
- Re-run the same measurement; report before → after with the median ("open: 4.9 s → 1.4 s, 3 runs each").
- Check nothing broke (tests) and memory did not balloon to buy the speed.
- Low-RAM phones (4 GB, PRoot): measure there if you can; datacentre numbers can be 3-10× faster. Say which machine the numbers come from.
