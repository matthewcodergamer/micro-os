# Written by Misty OS Smart Mode (Settings > Smart Mode); removed when it is
# turned off. Restart OpenCode after changing it.

# Extra MCP tools: misty (thinking, memory, task list and code map; offline) and Context7
# (current documentation for libraries and frameworks).
export OPENCODE_CONFIG=/root/.config/opencode/misty-smart-mode.json

# websearch tool (Exa's free hosted search; set EXA_API_KEY for higher limits).
export OPENCODE_ENABLE_EXA=1

# Room for long reasoning: up to 128K output tokens per reply, so a model set
# to a high or max reasoning effort (Ctrl+T in OpenCode) is not cut off.
export OPENCODE_EXPERIMENTAL_OUTPUT_TOKEN_MAX=131072
