---
name: misty-tdd
description: Use when fixing a bug or adding logic in a project that has tests (or should have them) - parsers, calculations, state machines, APIs, data transforms. Write a failing test first, then make it pass, so the fix is proven and stays fixed.
license: MIT
---

# Test first

1. **Find the test setup.** Look for `test/`, `tests/`, `__tests__/`, `*_test.go`, `pytest.ini`, `package.json` scripts, CI files. Run the existing suite once so you know its normal state.
2. **Write one failing test** that shows the bug or describes the new behaviour with a concrete example (input and expected output). Run it and watch it fail for the right reason - an assertion, not a typo.
3. **Make it pass with the smallest change.** Run that test again.
4. **Add the edge cases** that matter: empty input, very large input, unicode, missing file, network down, concurrent calls.
5. **Run the whole suite** to catch regressions.
6. **Refactor only while green**, then run the suite again.

## Rules
- A test that never failed proves nothing. Check that it fails without your fix.
- Test behaviour, not private details, so tests survive refactors.
- Never delete, skip or weaken an existing test to get green. If a test is wrong, say why and fix it on purpose.
- No test framework? For a script, a small `check.sh` with sample inputs and expected outputs is still far better than nothing.
