---
name: misty-security
description: Use when code touches secrets, passwords, tokens, logins, permissions, user input, files paths, shell commands, SQL, HTML output, network endpoints or dependencies, and when the user asks for a security review or fix. A checklist-driven method to find and fix real vulnerabilities without breaking the feature.
license: MIT
---

# Security work

## 1. Map what an attacker controls
List the inputs (HTTP params, files, environment, CLI args, messages, URLs, uploaded images) and where they flow (shell, SQL, filesystem, HTML, eval, deserialisers, redirects). Real bugs live where untrusted input meets a powerful sink.

## 2. Check the classic sinks
- **Paths**: resolve with `realpath` and require the result to stay inside the allowed root (check after following symlinks; decode URL encoding first). Reject absolute paths and `..`.
- **Shell**: never build a command string from input; pass an argument array (`execFile`, `subprocess.run([...])`), no `shell=True`.
- **SQL**: parameterised queries only.
- **HTML/JS**: escape output by context; no `innerHTML`/`dangerouslySetInnerHTML` with user data; set a CSP when you can.
- **Deserialisation**: no `pickle`/`yaml.load`/`eval` on untrusted data (`yaml.safe_load`, JSON).
- **Auth**: check permission on every request server-side, not just in the UI; constant-time comparison for secrets; rate limits on login.
- **Secrets**: never in code, logs, URLs, error messages or commits. Read from env or a secret store. Search: `rg -n --hidden -i '(api[_-]?key|secret|token|password)\s*[:=]'` and `git log -p | rg -i 'token|secret'` if a leak is suspected. A leaked secret must be rotated, not just deleted.
- **Dependencies**: `npm audit --omit=dev`, `pip-audit`, `osv-scanner` if available; prefer upgrading over pinning around.
- **Mobile/Android**: exported components, world-readable files, cleartext HTTP, WebView `addJavascriptInterface`, storing tokens unencrypted.

## 3. Fix and prove
- Write an exploit test first: the malicious input that works today (`../../etc/passwd`, `'; DROP TABLE`, `<script>`). It must fail after the fix, and normal inputs must still work.
- Fix at the boundary with an allow-list, not a growing deny-list of bad strings.
- Report: the vulnerability, how it could be exploited, the fix, the test. Do not exaggerate severity, and do not publish exploit details for third-party software without the user's say.
