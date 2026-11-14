#!/bin/sh

LOG=/var/log/lid-suspend.log
log() { printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$LOG"; }

# acpid passes the event fields as arguments, e.g. "button/lid LID close".
if [ "$1" = "button/lid" ] && [ "$3" = "close" ]; then
	log "lid closed, cwd=$(pwd), suspending"
	printf 'mem\n' > /sys/power/state
	# The write returns after resume; invoke the existing post-resume hook.
	log "resumed"
	if [ -x /etc/acpi/carillon-resume.sh ]; then
		/etc/acpi/carillon-resume.sh post suspend >> "$LOG" 2>&1
		log "carillon-resume exit=$?"
	else
		log "carillon-resume.sh not executable"
	fi
fi
