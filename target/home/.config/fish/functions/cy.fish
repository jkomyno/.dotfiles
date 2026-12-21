# cy: Claude Code with no permission prompts
function cy --wraps claude -d "claude --dangerously-skip-permissions"
    claude --dangerously-skip-permissions $argv
end
