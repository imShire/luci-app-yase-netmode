#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT
mkdir -p "$tmp_dir/bin"

cat > "$tmp_dir/bin/uci" <<'EOF'
#!/bin/sh
[ "${2:-}" != "show" ] || exit 0
if [ "${2:-}" != "get" ]; then
	printf '%s\n' "$*" >> "$MOCK_UCI_MUTATIONS"
	exit 99
fi
case "$3" in
	network.wan.metric) echo 50 ;;
	network.usbwan.metric) echo 10 ;;
	*) exit 1 ;;
esac
EOF

cat > "$tmp_dir/bin/ip" <<'EOF'
#!/bin/sh
[ "${1:-}" = "-4" ] && shift
[ "${1:-}" = "route" ] || exit 1
shift
case "$1" in
	show)
		if [ "${2:-}" = "table" ]; then
			cat "$MOCK_ROUTES" "$MOCK_CONNECTED" "$MOCK_STATIC"
		else
			cat "$MOCK_ROUTES"
		fi
		;;
	add)
		printf '%s\n' "$*" >> "$MOCK_ROUTE_LOG"
		shift
		route="$*"
		if grep -Fqx "$route" "$MOCK_ROUTES"; then exit 2; fi
		printf '%s\n' "$route" >> "$MOCK_ROUTES"
		;;
	del)
		printf '%s\n' "$*" >> "$MOCK_ROUTE_LOG"
		shift
		route="$*"
		grep -Fqx "$route" "$MOCK_ROUTES" || exit 2
		grep -Fvx "$route" "$MOCK_ROUTES" > "$MOCK_ROUTES.new"
		mv "$MOCK_ROUTES.new" "$MOCK_ROUTES"
		;;
	replace)
		printf '%s\n' "$*" >> "$MOCK_ROUTE_LOG"
		shift
		if [ "$1" != "default" ]; then
			route="$*"
			grep -Fqx "$route" "$MOCK_CONNECTED" || printf '%s\n' "$route" >> "$MOCK_CONNECTED"
			exit 0
		fi
		route="$*"
		metric=0 device=""
		while [ "$#" -gt 0 ]; do
			if [ "$1" = "metric" ]; then metric="$2"; shift 2; continue; fi
			if [ "$1" = "dev" ]; then device="$2"; shift 2; continue; fi
			shift
		done
		awk -v device="$device" -v metric="$metric" -v route="$route" '
			{
				for (i = 1; i < NF; i++) if ($i == "dev" && $(i + 1) == device) {
					line = $0
					sub(/ metric [0-9]+/, "", line)
					print line " metric " metric
					found = 1
					next
				}
				print
			}
			END { if (!found) print route }
		' "$MOCK_ROUTES" > "$MOCK_ROUTES.new"
		mv "$MOCK_ROUTES.new" "$MOCK_ROUTES"
		;;
	*) exit 1 ;;
esac
EOF

cat > "$tmp_dir/bin/ping" <<'EOF'
#!/bin/sh
device="" target=""
while [ "$#" -gt 0 ]; do
	case "$1" in
		-I) device="$2"; shift 2 ;;
		-c|-W) shift 2 ;;
		-4|-q) shift ;;
		*) target="$1"; shift ;;
	esac
done
printf '%s %s\n' "$device" "$target" >> "$MOCK_PING_LOG"
[ ! -f "$MOCK_PING_DIR/$device.$target" ] || exit "$(cat "$MOCK_PING_DIR/$device.$target")"
exit 0
EOF

cat > "$tmp_dir/bin/logger" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$MOCK_LOGGER_LOG"
EOF

cat > "$tmp_dir/bin/ubus" <<'EOF'
#!/bin/sh
case "$*" in
	*network.interface.wan*) printf 'wan\n' ;;
	*network.interface.usbwan*) printf 'usbwan\n' ;;
esac
EOF

cat > "$tmp_dir/bin/jsonfilter" <<'EOF'
#!/bin/sh
input="$(cat)"
case "$input:$*" in
	wan:*].target|usbwan:*].target) echo 0.0.0.0 ;;
	wan:*nexthop) echo 192.168.6.250 ;;
	usbwan:*nexthop) echo 192.168.140.14 ;;
	wan:*ipv4-address*address) echo 192.168.6.212 ;;
	usbwan:*ipv4-address*address) echo 192.168.140.96 ;;
	wan:*ipv4-address*mask|usbwan:*ipv4-address*mask) echo 24 ;;
esac
EOF

cat > "$tmp_dir/bin/ipcalc.sh" <<'EOF'
#!/bin/sh
case "$1" in
	192.168.6.212/24) printf 'NETWORK=192.168.6.0\nPREFIX=24\n' ;;
	192.168.140.96/24) printf 'NETWORK=192.168.140.0\nPREFIX=24\n' ;;
	*) exit 1 ;;
esac
EOF

cat > "$tmp_dir/bin/yase-netmode" <<'EOF'
#!/bin/sh
if [ "${1:-}" = "status" ]; then
	echo active4=wan
else
	printf '%s\n' "$*" >> "$MOCK_RECONCILE_LOG"
fi
EOF

chmod +x "$tmp_dir/bin/"*
export PATH="$tmp_dir/bin:$PATH"
export MOCK_ROUTES="$tmp_dir/routes"
export MOCK_CONNECTED="$tmp_dir/connected"
export MOCK_STATIC="$tmp_dir/static-routes"
export MOCK_ROUTE_LOG="$tmp_dir/route.log"
export MOCK_PING_DIR="$tmp_dir/ping"
export MOCK_PING_LOG="$tmp_dir/ping.log"
export MOCK_LOGGER_LOG="$tmp_dir/logger.log"
export MOCK_RECONCILE_LOG="$tmp_dir/reconcile.log"
export MOCK_UCI_MUTATIONS="$tmp_dir/uci-mutations.log"
mkdir -p "$MOCK_PING_DIR"
: > "$MOCK_CONNECTED"
printf '%s\n' '192.168.3.0/24 via 192.168.6.250 dev wan proto static metric 50' > "$MOCK_STATIC"
: > "$MOCK_ROUTE_LOG"
: > "$MOCK_PING_LOG"
: > "$MOCK_LOGGER_LOG"
: > "$MOCK_RECONCILE_LOG"

# Load the real functions without running the script's command dispatcher.
sed '/^read_health_settings$/,$d' "$repo_dir/root/usr/sbin/yase-netmode" > "$tmp_dir/functions.sh"
# shellcheck source=/dev/null
. "$tmp_dir/functions.sh"
HEALTH_STATE_FILE="$tmp_dir/health"
HEALTH_TIMEOUT=2
HEALTH_FAILURES=10
HEALTH_RECOVERIES=10
HEALTH_TARGETS="223.5.5.5 119.29.29.29"
WAN_DEVICE=usb0
WAN_UP=1
MODEM_DEVICE=wan
MODEM_UP=1
MODEM_PRIMARY=usbwan

fail() {
	printf 'FAIL: %s\n' "$1" >&2
	if [ -f "$MOCK_ROUTES" ]; then printf '%s\n' 'Routes:' >&2; cat "$MOCK_ROUTES" >&2; fi
	if [ -s "$MOCK_ROUTE_LOG" ]; then printf '%s\n' 'Route commands:' >&2; cat "$MOCK_ROUTE_LOG" >&2; fi
	if [ -s "$MOCK_UCI_MUTATIONS" ]; then printf '%s\n' 'Unexpected UCI commands:' >&2; cat "$MOCK_UCI_MUTATIONS" >&2; fi
	exit 1
}

assert_eq() {
	[ "$1" = "$2" ] || fail "$3 (expected=$2 actual=$1)"
}

# Every configured target must succeed; a single responsive target is not enough.
probe_uplink wan || fail "two successful targets should pass"
printf '1\n' > "$MOCK_PING_DIR/usb0.119.29.29.29"
if probe_uplink wan; then fail "one failed target must fail the whole probe"; fi
printf '0\n' > "$MOCK_PING_DIR/usb0.119.29.29.29"
printf '1\n' > "$MOCK_PING_DIR/usb0.223.5.5.5"
if probe_uplink wan; then fail "a failed first target must fail the whole probe"; fi
rm -f "$MOCK_PING_DIR/usb0.223.5.5.5"
probe_uplink wan || fail "both recovered targets should pass"
printf 'PASS: both health targets are required\n'

# Nine failures keep the preferred route; the tenth marks it down.
MONITOR_WAN_STATE=up
WAN_FAILURE_COUNT=0
WAN_RECOVERY_COUNT=0
MONITOR_MODEM_STATE=up
MODEM_FAILURE_COUNT=0
MODEM_RECOVERY_COUNT=0
MONITOR_CHANGED=0
for round in 1 2 3 4 5 6 7 8 9; do
	update_uplink_health wan 1
	assert_eq "$MONITOR_WAN_STATE" up "failure $round must not switch"
done
update_uplink_health wan 1
assert_eq "$MONITOR_WAN_STATE" down "tenth failure must switch"
for round in 1 2 3 4 5 6 7 8 9; do
	update_uplink_health wan 0
	assert_eq "$MONITOR_WAN_STATE" down "recovery $round must not switch back"
done
update_uplink_health wan 0
assert_eq "$MONITOR_WAN_STATE" up "tenth full recovery must switch back"
printf 'PASS: 10-failure and 10-recovery thresholds\n'

cat > "$MOCK_ROUTES" <<'EOF'
default via 192.168.140.14 dev usb0 proto static src 192.168.140.96 metric 10
default via 192.168.6.250 dev wan proto static src 192.168.6.212 metric 50
EOF
cat > "$MOCK_CONNECTED" <<'EOF'
192.168.140.0/24 dev usb0 proto static scope link src 192.168.140.96 metric 10
192.168.6.0/24 dev wan proto static scope link src 192.168.6.212 metric 50
EOF
WAN_DEVICE=wan
MODEM_DEVICE=usb0
WAN_HEALTH=up
MODEM_HEALTH=down
apply_health_routes
grep -q '^default via 192.168.140.14 dev usb0 proto static src 192.168.140.96 metric 1010$' "$MOCK_ROUTES" || fail "failed modem route was not demoted"
grep -q '^default via 192.168.6.250 dev wan proto static src 192.168.6.212 metric 50$' "$MOCK_ROUTES" || fail "healthy WAN route changed unexpectedly"
assert_eq "$(grep -c ' dev usb0 ' "$MOCK_ROUTES")" 1 "demotion must leave exactly one modem default route"

# Reproduce the observed `replace` failure: original metric 10 still exists
# alongside 1010. Reconciliation must remove 10 rather than add another 1010.
printf '%s\n' 'default via 192.168.140.14 dev usb0 proto static src 192.168.140.96 metric 10' >> "$MOCK_ROUTES"
apply_health_routes
assert_eq "$(grep -c ' dev usb0 ' "$MOCK_ROUTES")" 1 "duplicate modem routes were not collapsed"
grep -q 'dev usb0 .* metric 1010$' "$MOCK_ROUTES" || fail "duplicate cleanup removed the offline route"
if grep -q 'dev usb0 .* metric 10$' "$MOCK_ROUTES"; then fail "old preferred metric survived demotion"; fi

# Simulate DHCP/netifd restoring its original metric while health is still down.
sed -i 's/metric 1010/metric 10/' "$MOCK_ROUTES"
apply_health_routes
grep -q 'dev usb0 .* metric 1010$' "$MOCK_ROUTES" || fail "a renewed route was not demoted again"
MODEM_HEALTH=up
apply_health_routes
grep -q 'dev usb0 .* metric 10$' "$MOCK_ROUTES" || fail "recovered modem metric was not restored"
printf 'PASS: route demotion, DHCP reassertion, and failback\n'

# Reproduce the observed renewal failure: netifd still has address/gateway data,
# but the kernel has lost both the connected and default WAN routes.
sed -i '/ dev wan /d' "$MOCK_ROUTES" "$MOCK_CONNECTED"
: > "$MOCK_ROUTE_LOG"
WAN_HEALTH=unknown
ensure_policy_route wan || fail "missing WAN route repair returned an error"
grep -q '^default via 192.168.6.250 dev wan proto static src 192.168.6.212 metric 50$' "$MOCK_ROUTES" || fail "missing WAN default route was not rebuilt"
grep -q '^replace 192.168.6.0/24 dev wan proto static scope link src 192.168.6.212 metric 50$' "$MOCK_ROUTE_LOG" || fail "overlapping connected route was not rebuilt"
sed -i '/ dev wan /d' "$MOCK_ROUTES" "$MOCK_CONNECTED"
WAN_HEALTH=down
ensure_policy_route wan || fail "failed WAN route repair returned an error"
grep -q 'dev wan .* metric 1050$' "$MOCK_ROUTES" || fail "repaired failed WAN route did not stay offline"
WAN_HEALTH=up
printf 'PASS: missing DHCP connected/default routes are rebuilt safely\n'

# The default route may survive while only the connected route is lost.
sed -i '/ dev wan /d' "$MOCK_CONNECTED"
: > "$MOCK_ROUTE_LOG"
ensure_policy_route wan || fail "connected-only repair returned an error"
grep -q '^replace 192.168.6.0/24 dev wan proto static scope link src 192.168.6.212 metric 50$' "$MOCK_ROUTE_LOG" || fail "connected-only loss was not repaired"
grep -q 'dev wan .* metric 1050$' "$MOCK_ROUTES" || fail "connected-only repair unexpectedly changed the existing default route"

# A netifd default without a nexthop is valid for point-to-point links.
sed -i '/ dev wan /d' "$MOCK_ROUTES"
jsonfilter() {
	case "$*" in
		*nexthop) return 0 ;;
		*) command jsonfilter "$@" ;;
	esac
}
ensure_policy_route wan || fail "gatewayless route repair returned an error"
unset -f jsonfilter
grep -q '^default dev wan proto static src 192.168.6.212 metric 50$' "$MOCK_ROUTES" || fail "gatewayless default route was not rebuilt"
grep -Fqx '192.168.3.0/24 via 192.168.6.250 dev wan proto static metric 50' "$MOCK_STATIC" || fail "unrelated internal static route was modified"
printf 'PASS: connected-only repair, gatewayless route, and static-route preservation\n'

# Run the real entry point, not only sourced functions: status must stay read-only.
dash "$repo_dir/root/usr/sbin/yase-netmode" status > "$tmp_dir/status.out"
grep -q '^mode=wan_first$' "$tmp_dir/status.out" || fail "status dispatcher did not preserve the default mode"
grep -q '^health_enabled=1$' "$tmp_dir/status.out" || fail "health checks should default to enabled"
grep -q '^health_interval=5$' "$tmp_dir/status.out" || fail "health interval default is not 5 seconds"
grep -q '^health_failures=10$' "$tmp_dir/status.out" || fail "failure threshold default is not 10"
grep -q '^health_recoveries=10$' "$tmp_dir/status.out" || fail "recovery threshold default is not 10"
[ ! -s "$MOCK_UCI_MUTATIONS" ] || fail "status attempted to modify UCI configuration"
if dash "$repo_dir/root/usr/sbin/yase-netmode" invalid-command >/dev/null 2>&1; then
	fail "an invalid command should be rejected"
fi
[ ! -s "$MOCK_UCI_MUTATIONS" ] || fail "invalid command attempted to modify UCI configuration"
printf 'PASS: real status and invalid-command dispatch\n'

# Exercise the real hotplug event filters. Substitute only the executable path.
sed "s|/usr/sbin/yase-netmode|$tmp_dir/bin/yase-netmode|g" \
	"$repo_dir/root/etc/hotplug.d/iface/95-yase-netmode" > "$tmp_dir/hotplug.sh"
: > "$MOCK_RECONCILE_LOG"
INTERFACE=wan6 ACTION=ifdown DEVICE=wan dash "$tmp_dir/hotplug.sh"
[ ! -s "$MOCK_RECONCILE_LOG" ] || fail "wan6 ifdown can retrigger its own reconcile loop"
INTERFACE=usbwan ACTION=ifdown DEVICE=usb0 dash "$tmp_dir/hotplug.sh"
# Two identical status readings end the retry loop; wait for it to finish so its
# writes cannot contaminate the independent DHCP-hook assertion below.
sleep 4
[ -s "$MOCK_RECONCILE_LOG" ] || fail "usbwan ifdown did not trigger reconcile"
printf 'PASS: IPv6 self-loop blocked and IPv4 failover event retained\n'

# DHCP renew/deconfig hooks: only renew and bound may schedule route repair.
sed "s|/usr/sbin/yase-netmode|$tmp_dir/bin/yase-netmode|g" \
	"$repo_dir/root/etc/udhcpc.user.d/95-yase-netmode" > "$tmp_dir/dhcp-hook.sh"
: > "$MOCK_RECONCILE_LOG"
INTERFACE=wan dash "$tmp_dir/dhcp-hook.sh" deconfig
[ ! -s "$MOCK_RECONCILE_LOG" ] || fail "DHCP deconfig unexpectedly triggered route repair"
INTERFACE=wan dash "$tmp_dir/dhcp-hook.sh" renew
sleep 2
[ -s "$MOCK_RECONCILE_LOG" ] || fail "DHCP renew did not trigger route repair"
printf 'PASS: DHCP renewal hook triggers only on bound/renew\n'

printf 'All yase-netmode tests passed.\n'
