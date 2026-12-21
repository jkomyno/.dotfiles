# ccy: Claude Code with no permission prompts
function ccy --wraps claude -d "claude --dangerously-skip-permissions"
    claude --dangerously-skip-permissions $argv
end
