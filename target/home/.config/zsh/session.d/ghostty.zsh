# Ghostty 1.4.0 rejects whitespace in OSC 7 hostnames (ghostty-org/ghostty#14971).
[[ $OSTYPE == darwin* && ${TERM_PROGRAM:-} == ghostty &&
   ${TERM_PROGRAM_VERSION:-} == 1.4.0 && $HOST == *[[:space:]]* &&
   -z ${SSH_CONNECTION:-}${SSH_TTY:-} ]] || return 0
(( ! $+functions[_dotfiles_ghostty_report_pwd] )) || return 0
(( $+functions[_ghostty_report_pwd] || $+functions[_ghostty_deferred_init] )) || return 0

autoload -Uz add-zsh-hook
_dotfiles_fix_ghostty_cwd() {
  builtin functions -c _ghostty_report_pwd _dotfiles_ghostty_report_pwd || return
  _ghostty_report_pwd() {
    builtin local HOST=localhost
    _dotfiles_ghostty_report_pwd
  }

  add-zsh-hook -d precmd _dotfiles_fix_ghostty_cwd
  builtin unfunction _dotfiles_fix_ghostty_cwd
  _ghostty_report_pwd
}

if (( $+functions[_ghostty_report_pwd] )); then
  _dotfiles_fix_ghostty_cwd
else
  add-zsh-hook precmd _dotfiles_fix_ghostty_cwd
fi
