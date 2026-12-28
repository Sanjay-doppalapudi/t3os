#!/usr/bin/env bash
# Waits for a PC after Ubuntu installs and follows first boot until the final
# restart finishes. Prints one line per new step so an agent can run it in the
# background and report progress.
#   stick/wait.sh <user> <build-id> [<name>] [<ssh option>...]
# The build ID is in the last line of stick/build.sh. It separates this PC from
# others built on this computer, which share an SSH host key. Give <name> when
# you know the hostname; pass any SSH options (such as -i ~/.ssh/t3os) after it,
# or with no name. If the PC gets a new address, for example after a restart,
# wait.sh finds it again. Ends with "ready: <address>".
# Exit codes: 0 ready, 2 ready with something missing (failed steps, Tailscale
# not joined, or no final status), 1 not ready after 90 minutes.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
user=${1:?usage: wait.sh <user> <build-id> [<name>] [<ssh option>...]}
build=${2:?usage: wait.sh <user> <build-id> [<name>] [<ssh option>...]}
shift 2
name=''
if (($#)) && [[ $1 != -* ]]; then # no host name starts with "-", so that is an ssh option
  name=$1
  shift
fi
known=${T3OS_HOME:-$HOME/.config/t3os}/known_hosts

# The first three lines are the build ID, the name and the step on the screen.
# After the last restart, the PC can report "fixed name" or "new install" before
# "restarted". Only then does systemd skip first boot because `done` is there.
ask() { # <address> [<ssh option>]...
  local address=$1
  shift
  # A PC with a busy disk can take the connection and then say nothing, so stop after
  # 30 seconds. macOS has no `timeout`.
  python3 -c 'import os, signal, sys; signal.alarm(30); os.execvp("ssh", ["ssh", *sys.argv[1:]])' \
    -o BatchMode=yes -o ConnectTimeout=5 -o ServerAliveInterval=5 -o StrictHostKeyChecking=yes \
    -o UserKnownHostsFile="$known" "$@" "$user@$address" "waited=$SECONDS"'
    cat /etc/t3os/build-id; host=$(hostname); echo "$host"
    echo "$(sed -n "s/^  t3os: //p" /etc/issue)"
    if [ -e /var/lib/t3os/done ] && [ "$(systemctl show -p ConditionResult --value t3os-firstboot)" = no ]; then
      if [ -n "$host" ] && grep -Fxq "T3OS_HOSTNAME=$host" /etc/t3os/settings; then
        echo "fixed name"
      else
        # Compare ages on the PC itself. Its clock can differ from the setup computer.
        find /var/lib/t3os/done -newermt "$waited seconds ago" ! -newermt now -printf "new install\n"
      fi
      echo restarted
    fi' </dev/null
} 2>/dev/null
# Several PCs from one stick have the same build ID. The PC is called t3os until its first
# boot gives it its name. Without a <name>, the first name that it gets counts.
ours() { # <reply of ask> <address>
  local its_build its_name at_start=''
  { read -r its_build && read -r its_name; } <<<"$1" || return 1
  # A PC found before power-on may need several tries to give its first status.
  if [[ $unanswered == *" $2 "* ]]; then
    unanswered=${unanswered/" $2 "/}
    at_start=1
  fi
  [[ $its_build == "$build" && $old != *" $its_name "* ]] || return 1
  if [[ -z $name && -n $at_start && $1 == *$'\nrestarted' ]]; then
    # A PC with a generated name can finish first boot while we wait for its first reply.
    if [[ -z $first && ( $1 == *$'\nfixed name\nrestarted' ||
                         $1 == *$'\nnew install\nrestarted' ) ]]; then
      name=$its_name
      return 0
    fi
    old+=" $its_name "
    say "skipping $its_name (already ready). Give its name to wait for it"
    return 1
  fi
  if [[ $its_name == t3os && $name != t3os ]]; then
    # Any PC from this stick can still be called t3os. Save its progress, but
    # keep looking for our PC and for those that were ready when we started.
    if [[ -z $address && $1 != *$'\nrestarted' ]]; then pending=${pending:-$1}; fi
    return 1
  fi
  [[ -z $name || $its_name == "$name" ]] && name=$its_name
}
say() { printf '%3d min  %s\n' $((SECONDS / 60)) "$*"; }

address='' last='' misses=0 changed=$SECONDS warned='' old='' first=1 unanswered=''
say "waiting for the PC (no network while Ubuntu installs)"
while ((SECONDS < 5400)); do
  if [[ -z $address ]]; then
    pending=''
    for found in $("$here/find.sh" 2>/dev/null | cut -d' ' -f1); do
      if [[ -n $first ]]; then unanswered+=" $found "; fi
      reply=$(ask "$found" "$@") && ours "$reply" "$found" || continue
      address=$found
      say "found PC at $address"
      break
    done
    first=
    [[ -n $address ]] || reply=$pending
  elif ! reply=$(ask "$address" "$@") || ! ours "$reply" "$address"; then
    reply=''
  fi
  if [[ -n $reply ]]; then
    step=$(sed -n 3p <<<"$reply")
    if [[ $step != "$last" ]]; then
      say "$step"
      last=$step changed=$SECONDS warned=''
    fi
  fi
  if [[ -n $address ]]; then
    if [[ -n $reply ]]; then
      misses=0
      if [[ $reply == *$'\nrestarted' ]]; then
        # The other texts say what is missing. Repeat them, they can be far above.
        code=0
        [[ $step == "ready: "* && $step != *"Tailscale not joined"* ]] || code=2
        ((code == 0)) || say "incomplete: ${step:-no final status from the PC}"
        echo "ready: $address"
        exit $code
      fi
    elif ((++misses == 3)); then
      say "no answer from $address (restarting or new address). Searching again"
      address=''
    fi
  fi
  if ((SECONDS - changed > 900)) && [[ -z $warned ]]; then
    say "no progress for 15 minutes. Check the screen of the PC"
    warned=1
  fi
  sleep 10
done
echo "wait: not ready after 90 minutes. Last step: ${last:-PC not found}" >&2
exit 1
