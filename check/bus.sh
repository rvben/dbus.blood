#!/bin/sh
# Usage: bus.sh <program>
# Starts a message bus of its own, runs `check` on it, and has the D-Bus tools of GLib and systemd use
# what it offers. Needs Linux with dbus-daemon, gdbus, busctl and python3. Prints a line per check and
# ends with an error when one is not so.
set -eu
program=$1
here=$(cd "$(dirname "$0")" && pwd)
if [ -z "${DBUS_CHECK_INSIDE:-}" ]; then
    DBUS_CHECK_INSIDE=1 exec timeout 60 dbus-run-session -- "$0" "$program"
fi

work=$(mktemp -d)
service=
monitor=
# shellcheck disable=SC2329
finish() {
    [ -z "$monitor" ] || kill "$monitor" 2>/dev/null || true
    [ -z "$service" ] || kill "$service" 2>/dev/null || true
    rm -rf "$work"
}
trap finish EXIT
name=org.example.Check
path=/org/example/Check
bad=0

# same <what> <wanted> <got>
same() {
    if [ "$2" = "$3" ]; then echo "ok: $1"; else
        bad=1
        printf 'not so: %s\n  wanted: %s\n  got:    %s\n' "$1" "$2" "$3"
    fi
}
# holds <what> <text> <in>
holds() {
    case $3 in *"$2"*) echo "ok: $1" ;; *)
        bad=1
        printf 'not so: %s\n  wanted: %s\n  in:     %s\n' "$1" "$2" "$3" ;;
    esac
}
# Waits until a file has a text, 10 seconds at most.
await() {
    tries=0
    until grep -qF -- "$2" "$1"; do
        tries=$((tries + 1))
        if [ "$tries" -gt 100 ]; then
            echo "not so: '$2' appears in time" >&2
            cat "$1" >&2
            exit 1
        fi
        sleep 0.1
    done
}

"$program" >"$work/service" 2>&1 &
service=$!
await "$work/service" serving
cat "$work/service"

call() { method=$1; shift; gdbus call --session --timeout 10 --dest "$name" --object-path "$path" --method "$method" "$@" 2>&1 || true; }

same "every type survives a call from GLib" \
    "(byte 0xff, true, int16 -2, uint16 65535, -3, uint32 4000000000, int64 -9000000000000000000, uint64 18000000000000000000, 1.5, 'héllo', objectpath '/a/b', signature 'a{sv}', {'one': <1>, 'two': <'2'>}, (7, 'seven'), [byte 0x01, 0x02, 0x03], <[('x', 1.25)]>)" \
    "$(call $name.Echo 255 true 'int16 -2' 65535 'int32 -3' 4000000000 'int64 -9000000000000000000' 18000000000000000000 1.5 "'héllo'" "'/a/b'" "'a{sv}'" "{'one': <1>, 'two': <'2'>}" "(7, 'seven')" "[byte 1, 2, 3]" "<[('x', 1.25)]>")"
same "a call from systemd" \
    'ay 3 1 2 3' \
    "$(busctl --user call $name $path $name EchoBytes ay 3 1 2 3 2>&1 || true)"
same "an empty byte array from systemd" \
    'ay 0' "$(busctl --user call $name $path $name EchoBytes ay 0 2>&1 || true)"
same "binary data including NUL survives a GLib round trip" \
    '([byte 0x00, 0x80, 0xff, 0x00],)' "$(call $name.EchoBytes '[byte 0, 128, 255, 0]')"
holds "an error keeps its name and text" \
    "GDBus.Error:org.example.Check.Error.Refused: not today" "$(call $name.Refuse)"
holds "wrong arguments from dbus-send are refused" \
    "org.freedesktop.DBus.Error.InvalidArgs" "$(dbus-send --session --print-reply --dest=$name $path $name.Ring uint32:1 2>&1 || true)"
holds "an unknown method is refused" \
    "org.freedesktop.DBus.Error.UnknownMethod" "$(dbus-send --session --print-reply --dest=$name $path $name.NoSuchMethod 2>&1 || true)"
same "the service still answers systemd after rejected calls" \
    'u 0' "$(busctl --user get-property $name $path $name Rings 2>&1 || true)"
holds "an unknown object is refused" \
    "org.freedesktop.DBus.Error.UnknownObject" "$(dbus-send --session --print-reply --dest=$name /elsewhere $name.Ring string:x 2>&1 || true)"

same "the bus refuses to send us a descriptor, which we cannot take" \
    "org.freedesktop.DBus.Error.NotSupported" "$(python3 "$here/descriptor.py" $name $path 2>&1 || true)"
same "that does not end our connection" "()" "$(call org.freedesktop.DBus.Peer.Ping)"

gdbus monitor --session --dest $name --object-path $path >"$work/monitor" 2>&1 &
monitor=$!
await "$work/monitor" "is owned by"
same "a call that rings" "()" "$(call $name.Ring "'door'")"
await "$work/monitor" Rang
await "$work/monitor" PropertiesChanged
holds "others hear the signal" "$path: $name.Rang ('door', uint32 1)" "$(cat "$work/monitor")"
holds "others hear about the property" \
    "PropertiesChanged ('$name', {'Rings': <uint32 1>}, @as [])" "$(cat "$work/monitor")"

same "a property" "u 1" "$(busctl --user get-property $name $path $name Rings 2>&1 || true)"
same "all properties" "({'Rings': <uint32 1>, 'Label': <'a bell'>},)" \
    "$(call org.freedesktop.DBus.Properties.GetAll "'$name'")"
holds "a property cannot be written" "not be written" \
    "$(call org.freedesktop.DBus.Properties.Set "'$name'" "'Label'" "<'x'>" | sed 's/cannot be/not be/')"
same "ping" "()" "$(call org.freedesktop.DBus.Peer.Ping)"

described=$(gdbus introspect --session --dest $name --object-path $path 2>&1 || true)
holds "GLib reads the description of a signal" "Rang(s " "$described"
holds "GLib reads the description of a property" "readonly s Label = 'a bell';" "$described"
listed=$(busctl --user --no-pager --no-legend introspect $name $path 2>&1 || true)
holds "systemd reads the description of a method" ".EchoBytes" "$listed"
holds "the object is found from the root" "$path" "$(busctl --user --list tree $name 2>&1 || true)"

same "stop" "()" "$(call $name.Stop)"
wait "$service" && ended=0 || ended=$?
service=
same "the service ends well" 0 "$ended"
exit $bad
