#!/usr/bin/env bash
# Run the external echo server of c33-egress-control on a Linux host outside
# the cluster: a tiny HTTP server that replies with the source address it sees,
# so you can tell which address the cluster's traffic leaves with. This is a
# plain test host, not a BGP router: any Linux host with python3 and systemd
# the nodes can reach works (the fabric router host is a convenient one). The
# script never touches FRR, the firewall or any other service on the host.
#
# usage: labs/c33-egress-control/router/echo-server.sh show|apply|remove|status
#
#   show    print the command that apply would run (changes nothing)
#   apply   start the echo server as a transient systemd unit (ond-c33-echo),
#           as an unprivileged dynamic user, listening on C33_ECHO_PORT on all
#           of the host's addresses. Transient: gone after a reboot.
#   remove  stop the unit
#   status  the unit's state, the last requests it logged (the source addresses
#           the cluster used), and a request from the host itself
#
# Values come from the same environment profile as the lab (envs/local.env):
#   C33_ECHO_PORT  port to listen on (default 8088); C33_ECHO_URL must use it
#   C33_ECHO_SSH   optional, used only here and by verify.sh: user@host to run
#                  on (passwordless sudo, for systemd-run); empty or "local"
#                  runs on this machine with sudo
# If the host runs a firewall, allow TCP C33_ECHO_PORT from the EgressIP's
# subnet; this script doesn't change it.
set -euo pipefail

LAB_ID=c33-egress-control
OND_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
# shellcheck source=lib/render.sh
. "$OND_ROOT/lib/render.sh"
load_env
export_lab_defaults "$LAB_ID"
UNIT=ond-c33-echo
PORT="$C33_ECHO_PORT"

on_host() {
  if [ -n "${C33_ECHO_SSH:-}" ] && [ "$C33_ECHO_SSH" != local ]; then
    ssh -o BatchMode=yes -o ConnectTimeout=8 -o LogLevel=ERROR "$C33_ECHO_SSH" "$1"
  else
    bash -c "$1"
  fi
}

# The server: one line back, the caller's address. Each request is logged to
# the journal as "<source address> - - [time] "GET / ..." 200 -".
SERVER='import http.server as h, sys
class Echo(h.BaseHTTPRequestHandler):
    def do_GET(self):
        body = (self.client_address[0] + "\n").encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
h.ThreadingHTTPServer(("", int(sys.argv[1])), Echo).serve_forever()'

start_cmd() {
  printf 'sudo -n systemd-run --unit %s --description %q -p DynamicUser=yes -p Environment=PYTHONUNBUFFERED=1 python3 -c %q %s' \
    "$UNIT" "c33-egress-control echo server" "$SERVER" "$PORT"
}

case "${1:-}" in
  show)
    echo "# on ${C33_ECHO_SSH:-this host}"
    echo "$(start_cmd)" ;;
  apply)
    if on_host "systemctl is-active --quiet $UNIT"; then
      echo "$UNIT is already running. check: $0 status"; exit 0
    fi
    on_host "sudo -n systemctl reset-failed $UNIT 2>/dev/null || true; $(start_cmd)"
    echo "started $UNIT on port $PORT. check: $0 status" ;;
  remove)
    on_host "sudo -n systemctl stop $UNIT 2>/dev/null || true; sudo -n systemctl reset-failed $UNIT 2>/dev/null || true"
    echo "removed" ;;
  status)
    echo "### unit $UNIT"
    on_host "systemctl status $UNIT --no-pager --lines=0 2>&1 | grep -E 'service -|Active:|Main PID:' || echo 'not running'"
    echo "### last requests (the first field is the source address the server saw)"
    on_host "sudo -n journalctl -u $UNIT --no-pager -o cat -n 10 2>/dev/null | grep -F 'HTTP/' || echo 'none yet'"
    echo "### a request from the host itself"
    on_host "curl -s -m 3 http://127.0.0.1:$PORT/ || echo 'no answer'" ;;
  *) echo "usage: $0 show|apply|remove|status" >&2; exit 2 ;;
esac
