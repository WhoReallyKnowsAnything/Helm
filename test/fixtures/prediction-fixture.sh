# Sourced by the prediction tests, never run. pf_make_root DIR builds a stand-in
# Helm tree holding the four covered parts, markers included.
pf_make_root() {
    local d="$1"
    mkdir -p "$d/orchestration/prompts" "$d/orchestration/lib"
    printf 'orchestrator prompt text\n' > "$d/orchestration/prompts/task-drafting-mode.md"
    printf 'worker prompt text\n' > "$d/orchestration/prompts/worker-dependency-awareness.md"
    printf '%s\n' 'echo before' '# prompt-text:begin' 'dispatch text line one' \
        'dispatch text line two' '# prompt-text:end' 'echo after' > "$d/orchestration/lib/dispatch-task.sh"
    printf '%s\n' 'echo head' '# prompt-text:begin' 'rules text a' '# prompt-text:end' \
        'echo middle' '# prompt-text:begin' 'rules text b' '# prompt-text:end' 'echo tail' \
        > "$d/orchestration/lib/worker-rules.sh"
}
# pf_make_result OUT VARIANT MODEL PASSED TOTAL COST COVEREDHASH: a canned bench results file holding only
# the fields the pair rule and the outcome step read. changePromptHash is the worker-prompt-only hash no rule reads.
pf_make_result() {
    jq -n --arg v "$2" --arg m "$3" --argjson p "$4" --argjson t "$5" --argjson c "$6" --arg h "$7" \
        '{schema: 1, reps: 1, variant: $v, modelAlias: $m, models: ["claude-" + $m + "-stub"],
          tasks: [{task: "off-by-one"}, {task: "docstring"}],
          aggregate: {passed: $p, total: $t, costUsd: $c}, changeCoveredHash: $h,
          changePromptHash: "2222222222222222222222222222222222222222222222222222222222222222"}' > "$1"
}
