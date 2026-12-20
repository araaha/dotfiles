alias \#='sudo'
alias \$=''
alias bconn="bluetoothctl connect 34:09:C9:68:FB:A3"
alias bdisc="bluetoothctl disconnect 34:09:C9:68:FB:A3"
alias cat="bat -pp --color=auto"
alias catt="command cat"
alias copy="wl-copy --trim-newline"
alias cp='cp -v'
alias cyme="sudo cyme --hide-buses -b icon -b name -b speed -t"
alias gdu="gdu -c"
alias gl="git log --graph --pretty=format:'%Cred%h%Creset -%C(yellow)%d%Creset %s %Cgreen(%cr) %C(bold blue)<%an>%Creset' --abbrev-commit"
alias gp="git push"
alias gs="git status"
alias lf="[ -n '$YAZI_LEVEL' ] && exit || yazi"
alias lg="lazygit"
alias ls="ls --color=always"
alias lsusb="sudo cyme --hide-buses -b icon -b name -b speed -t"
alias mega-cmd="env HOME=/home/araaha/.local/share/ mega-cmd"
alias ncdu="gdu -c"
alias nerdfetch="nitch -a"
alias nv="nvim"
alias orch="claude --agent orchestrator"
alias packages="ls -lt /var/lib/pacman/local/ --color=never | head -n 30 | tail -n +2 | tac | awk '{ print \$9}'"
alias pick="hyprpicker --autocopy --format hex"
alias reboot="sudo reboot"
alias shutdown="sudo poweroff"
alias ticker='ticker --sort=user --config="$HOME/.config/.ticker.yaml"'
alias tree="tree --noreport -C"
bat() {
    [[ $1 == cache ]] && { command bat "$@"; return }
    command bat --paging=always --pager="glimpse --label ${(q)1}" "$@"
}
email() {
    local id
    id=$(himalaya --json envelope list -s 1 | jq -r '.envelopes[0].id') || return
    himalaya --json message read "$id" \
        | jq -r '[.parts[] | .body.Html? // empty] | first // empty' \
        | cha -dT text/html \
        | glimpse
}
vpn() {
    if ip link show oracle &>/dev/null; then
        sudo wg-quick down oracle
    else
        sudo wg-quick up oracle
    fi
}
