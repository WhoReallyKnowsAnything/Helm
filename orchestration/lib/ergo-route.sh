#!/bin/bash
# orchestration/lib/ergo-route.sh -- opt-in Amazon Ergo worker model (DISPATCH_MODEL=ergo).
# The only Ergo code in Helm. Delete this file and `ergo` is an invalid model again.
# The proxy (LiteLLM) and its settings file live outside the repo:
# ~/.config/helm-ergo/ergo.sh up|down|status|claude. Helm starts it at launch (ErgoProxyLauncher) and never stops it.
# Needs _sq_quote from dispatch-task.sh. Reads no secrets: the settings file holds the key,
# and `claude --settings FILE` is what overrides ~/.claude/settings.json (Headroom base URL).

ERGO_DIR="${ERGO_DIR:-$HOME/.config/helm-ergo}"

# ergo_dispatch_check model: no-op unless model is ergo. Then the proxy must answer, and the
# settings file must exist (ergo.sh writes it on `claude`; --version exits at once).
ergo_dispatch_check() {
    [[ "$1" == ergo ]] || return 0
    if ! curl -sf -m 3 "${ERGO_HEALTH_URL:-http://127.0.0.1:4000/health/liveliness}" >/dev/null 2>&1; then
        echo "dispatch-task.sh: ergo proxy is not running (start it with $ERGO_DIR/ergo.sh up)" >&2
        return 1
    fi
    [[ -f "$ERGO_DIR/claude-settings.json" ]] || "$ERGO_DIR/ergo.sh" claude --version >/dev/null 2>&1 || true
    if [[ ! -f "$ERGO_DIR/claude-settings.json" ]]; then
        echo "dispatch-task.sh: ergo settings file missing: $ERGO_DIR/claude-settings.json" >&2
        return 1
    fi
}

# ergo_launch_flags: the model and settings flags for a worker's claude command.
# The model id is read from the settings file, so it is defined once, in ergo.sh.
ergo_launch_flags() {
    local f="$ERGO_DIR/claude-settings.json" m
    m="$(jq -r '.env.ANTHROPIC_MODEL // empty' "$f" 2>/dev/null)"
    if [[ -z "$m" ]]; then
        echo "dispatch-task.sh: ergo settings file missing or without ANTHROPIC_MODEL: $f" >&2
        return 1
    fi
    printf ' --model %s --settings %s' "$(_sq_quote "$m")" "$(_sq_quote "$f")"
}
