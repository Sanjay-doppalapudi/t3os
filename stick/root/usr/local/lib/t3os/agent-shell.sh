# shellcheck shell=bash
# Codex uses BASH_ENV. Bash skips it when stdin is a socket, and Claude passes
# one for commands with a heredoc, so its SessionStart hook also sources this
# file before each command. Use only builtins, even on repeats.
# A nested agent inherits both session IDs; T3OS_AGENT comes from the inner agent's
# own settings, so use it to pick the inner session ID.
case ${T3OS_AGENT:-} in
  claude) _t3os_key=${CLAUDE_CODE_SESSION_ID:-} ;;
  codex) _t3os_key=${CODEX_THREAD_ID:-} ;;
  *) _t3os_key=${CLAUDE_CODE_SESSION_ID:-${CODEX_THREAD_ID:-}} ;;
esac
if [[ $_t3os_key =~ ^[a-zA-Z0-9-]{1,64}$ ]]; then
  # Older T3 servers can still pass the shared viewer's DISPLAY to agents.
  # Keep explicit displays such as SSH forwarding and xvfb-run.
  if [[ -n ${T3OS_DISPLAY:-} ]]; then
    # Once per session, as with a private screen. A child shell keeps env -u DISPLAY and xvfb-run.
    if [[ ${T3OS_SCREEN:-} != "$_t3os_key $T3OS_DISPLAY" ]]; then
      export DISPLAY="$T3OS_DISPLAY" T3OS_SCREEN="$_t3os_key $T3OS_DISPLAY"
    fi
  elif [[ ${DISPLAY:-} == :99 ]]; then
    unset DISPLAY
  elif [[ -n ${T3OS_SCREEN:-} && ${DISPLAY:-} == "${T3OS_SCREEN#* }" &&
    ${T3OS_SCREEN% *} != "$_t3os_key" ]]; then
    unset DISPLAY # inherited from the outer agent, not set explicitly
  fi
  # Every account can write to /tmp. Trust a screen only in this user's own folder.
  if [[ -z ${DISPLAY:-} && -z ${T3OS_DISPLAY:-} && -O /tmp/t3os-spaces && ! -L /tmp/t3os-spaces &&
    -r /tmp/t3os-spaces/by-key/$_t3os_key ]] &&
    read -r _t3os_display <"/tmp/t3os-spaces/by-key/$_t3os_key" &&
    [[ ${T3OS_SCREEN:-} != "$_t3os_key $_t3os_display" ]] && # removed on purpose, such as env -u DISPLAY
    [[ $_t3os_display =~ ^:1[0-9][0-9]$ && -S /tmp/.X11-unix/X${_t3os_display#:} ]]; then
    # /proc/PID/environ won't show this export. Reserve the number even between commands.
    _t3os_register() {
      local pid stat fields key value mount inode
      IFS=' ' read -r pid stat </proc/self/stat || return 1
      IFS=' ' read -r -a fields <<<"${stat##*) }" || return 1  # start time is field 22
      # Identify the running Bash even if a package upgrade replaces /bin/bash.
      while IFS=$' \t' read -r key value; do
        case $key in
          mnt_id:) mount=$value ;;
          ino:) inode=$value ;;
        esac
      done 3</proc/self/exe </proc/self/fdinfo/3 || return 1
      [[ ${fields[19]:-} && ${mount:-} && ${inode:-} ]] &&
        printf '%s %s %s %s\n' "$pid" "${fields[19]}" "$mount" "$inode" >>"/tmp/t3os-spaces/shells-$_t3os_display"
    }
    if [[ $OSTYPE != linux* ]] || {
      _t3os_register &&
        # The screen could have closed before we registered.
        read -r _t3os_current <"/tmp/t3os-spaces/by-key/$_t3os_key" &&
        [[ $_t3os_current == "$_t3os_display" ]]
    } 2>/dev/null; then
      export DISPLAY="$_t3os_display" T3OS_SCREEN="$_t3os_key $_t3os_display"
    fi
    unset -f _t3os_register
    unset _t3os_current
  fi
fi
unset _t3os_key _t3os_display
