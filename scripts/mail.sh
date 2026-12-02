#!/usr/bin/env bash
# Carillon passes: account, message ID, mailbox.
if (( $# < 2 || $# > 3 )); then
    printf 'Usage: mail.sh ACCOUNT MESSAGE_ID [MAILBOX]\n' >&2
    exit 2
fi

message=$(himalaya -a "$1" -b imap message read --mailbox "${3:-INBOX}" -- "$2") || exit 1

# Skip headers and MIME metadata, rewrite HTML links as "text URL" so they
# survive tag stripping, then flatten to one line.
body=$(printf '%s\n' "$message" |
    awk 'body && !/^[[:space:]]*Content-/ && !/^\[[0-9]+\]/; /^[[:space:]]*$/ {body=1}' |
    tr '\n' ' ' |
    perl -pe '
        s{<(style|script)\b.*?</\1>}{ }gi;
        s{<a\b[^>]*?\bhref\s*=\s*(["\x27])\s*(https?://.*?)\1[^>]*>(.*?)</a>}{$3 $2 }gi;
        s{<(https?://[^<>\s]+)>}{ $1 }gi;
        s{<[^>]*>}{ }g;
        s{&nbsp;}{ }g;
        s{&amp;}{&}g;
    ' | tr -s '[:space:]' ' ')

# Everything except URLs, so codes are never picked out of a link.
text=$(printf '%s' "$body" | sed -E 's#https?://[^[:space:]]+# #g')

copy() {
    printf '%s' "$1" | wl-copy --type text/plain >/dev/null 2>&1
}

# An account link (password reset, email verification or magic sign-in) is a
# URL that says so in its own path, or else follows such wording (with no other
# URL in between).
account_link() {
    printf '%s' "$body" | perl -ne '
        my $words = qr/
            \b(?:re-?set|recover|change|forgot(?:ten)?|set(?:\ up)?|create|choose)\b[^.!?]{0,40}?\bpass-?word
          | \bpass-?word[\ -](?:re-?set|recovery)
          | \b(?:verify|confirm|validate|activate)\b[^.!?]{0,40}?\b(?:e-?mail|account|address|registration|sign[\ -]?up)
          | \b(?:e-?mail|account)[\ -](?:verification|confirmation|activation)
          | \b(?:magic|(?:sign|log)[\ -]?in)[\ -]link
          | \b(?:sign|log)[\ -]?(?:me\ )?in\b(?:\ to\b[^.!?]{0,40}?)?(?=[\ :]*(?:$|[<(\[]|(?:by\ |with\ )?(?:click|us|below|this)))
          | \bclick\b[^.!?]{0,30}?\bto\ (?:securely\ )?(?:sign|log)[\ -]?in\b
        /ix;
        my $path = qr{
            (?:re-?set|recover|forgot)[-_/]?(?:your[-_])?(?:pass|pw)
          | (?:pass(?:word)?|pwd?)[-_/]?(?:re-?set|recover)
          | (?:verify|confirm|activate)[-_/]?(?:e-?mail|account|registration|sign-?up)
          | (?:e-?mail|account)[-_/]?(?:verif|confirm|activat)
          | magic[-_]?(?:link|login|sign-?in)
        }ix;
        my $skip = qr/unsubscribe|privacy|terms|preferences|support|help|\.(?:png|jpe?g|gif|svg|css)\b/i;
        my (@by_path, @by_text);
        my $end = 0;
        while (m{https?://[^\s"\x27<>()\[\]]+}gi) {
            my ($url, $start, $next) = ($&, $-[0], $+[0]);
            my $before = substr($_, $end, $start - $end);
            $before = substr($before, -200) if length($before) > 200;
            $end = $next;
            $url =~ s/[.,;:!?]+$//;
            next if $url =~ $skip;
            if ($url =~ $path) {
                push @by_path, $url;
            } elsif ($before =~ $words) {
                push @by_text, $url;
            }
        }
        print((@by_path, @by_text)[0] // "");
    '
}

# A code is 4-8 letters/digits (optionally split as 123-456) containing a digit.
# Prefer one that follows a keyword like "code" or "OTP"; fall back to the
# first standalone digit-bearing token that isn't a year.
tok='(?=[A-Za-z0-9-]*\d)[A-Za-z0-9]{3,8}(?:-[A-Za-z0-9]{3,4})?'
code=$(printf '%s' "$text" |
    rg -oiP "(?:code|otp|pin|passcode|password|token|verification)\W(?:\w+\W+){0,6}?\K\b$tok\b" |
    head -n 1)

# A code next to a keyword wins, then an account link, then any code-like token.
if [[ -z $code ]]; then
    link=$(account_link)
    if [[ -n $link ]]; then
        copy "$link"
        exit 0
    fi
    code=$(printf '%s' "$text" |
        rg -oP "\b(?!(?:19|20)\d\d\b)$tok\b" |
        head -n 1)
fi
code=${code//-/}

[[ -n $code ]] || exit 0
copy "$code"
