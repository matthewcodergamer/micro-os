# Written by Misty OS Smart Mode (Settings > Smart Mode); removed when it is
# turned off. Restart OpenCode after changing it.

# websearch tool (Exa's free hosted search; set EXA_API_KEY for higher limits).
export OPENCODE_ENABLE_EXA=1

# Max thinking: DeepSeek V4.1 Flash and V4 Pro reason at reasoning effort
# "max" by default (Ctrl+T in OpenCode still picks low or high for a quick
# question), and answers may use up to 128K output tokens so long reasoning
# is not cut off.
export OPENCODE_CONFIG=/root/.config/opencode/misty-smart-mode.json
export OPENCODE_EXPERIMENTAL_OUTPUT_TOKEN_MAX=131072
