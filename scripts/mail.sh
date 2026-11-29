#!/usr/bin/env bash
# Carillon passes: account, message ID, mailbox.
if (( $# < 2 || $# > 3 )); then
    printf 'Usage: mail.sh ACCOUNT MESSAGE_ID [MAILBOX]\n' >&2
    exit 2
fi

message=$(himalaya -a "$1" -b imap message read --mailbox "${3:-INBOX}" -- "$2") || exit 1

# Skip headers, MIME metadata and HTML tags, then flatten to one line.
body=$(printf '%s\n' "$message" |
    awk 'body && !/^[[:space:]]*Content-/ && !/^\[[0-9]+\]/ {gsub(/<[^>]*>/, " "); print} /^[[:space:]]*$/ {body=1}' |
    sed 's/&nbsp;/ /g' | tr '\n' ' ' | tr -s '[:space:]' ' ')

# A code is 4-8 letters/digits (optionally split as 123-456) containing a digit.
# Prefer one that follows a keyword like "code" or "OTP"; fall back to the
# first standalone digit-bearing token that isn't a year.
tok='(?=[A-Za-z0-9-]*\d)[A-Za-z0-9]{3,8}(?:-[A-Za-z0-9]{3,4})?'
code=$(printf '%s' "$body" |
    rg -oiP "(?:code|otp|pin|passcode|password|token|verification)\W(?:\w+\W+){0,6}?\K\b$tok\b" |
    head -n 1)
if [[ -z $code ]]; then
    code=$(printf '%s' "$body" |
        rg -oP "\b(?!(?:19|20)\d\d\b)$tok\b" |
        head -n 1)
fi
code=${code//-/}

[[ -n $code ]] || exit 0
printf '%s' "$code" | wl-copy --type text/plain >/dev/null 2>&1
