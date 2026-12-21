# cx: Codex with no approval prompts and no sandbox
function cx --wraps codex -d "codex --dangerously-bypass-approvals-and-sandbox"
    codex --dangerously-bypass-approvals-and-sandbox $argv
end
