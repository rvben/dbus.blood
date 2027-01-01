# dbus

The client side of [D-Bus](https://www.freedesktop.org/wiki/Software/dbus/), the message bus of Linux desktops, in plain
[Blood](https://github.com/anomalyco/blood). Call methods, receive signals, and offer objects of your own. It links no
C library.

It comes as two packages:

- **`dbus`** has the wire format, the handshake and the state of a connection. It does no I/O and needs no
  capabilities: you pass in the bytes that arrived and the time, and it gives you bytes to send and events.
- **`dbus.io`** is a ready connection over a socket of the standard library. Start here.

## Use it

```sh
blood pkg add github:rvben/dbus.blood@v0.1.0 --name dbus --path dbus
blood pkg add github:rvben/dbus.blood@v0.1.0 --name dbus.io --path io --caps .Clock,.Env,.Net
```

Call a method and wait for the answer:

```blood
let bus = dbus.io.Bus.session()?   // or Bus.system()
defer bus.close()
// The destination, the path of the object, the interface, the method and its arguments.
let ask = dbus.method_call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "GetId", [])
let answer = bus.call(ask)?
// Nothing says that the other side answers what you expect, so these return an `Option`.
if answer.arg(0) is .Some(id) { /* id.as_str() */ }
```

Receive signals:

```blood
let rule = bus.link.add_match(dbus.Match {
    interface: "org.freedesktop.DBus.Properties"
    member: "PropertiesChanged"
    path: "/org/freedesktop/UPower"
}, std.sys.Clock.now())?
while bus.next_event(.None)? is .Some(event) {
    if event is .Signal { rules, message } && rules.contains(rule) { /* message.body */ }
}
```

Events wait until you take them, up to 16384. Signals that come after that are lost, which an `Overflow` event tells,
and calls of your objects are refused. A match that the bus refuses gives an `Unmatched` event.

Offer an object. Every object also answers `Introspectable`, `Properties` and `Peer.Ping`:

```blood
bus.link.export("/org/example/Clock", dbus.Interface {
    name: "org.example.Clock"
    methods: [dbus.Method { name: "Add", takes: "uu", gives: "u" }]
    properties: [dbus.Property { name: "Zone", value: dbus.Value.string("UTC") }]
})?
let _ = bus.link.request_name("org.example.Clock", 4u32, std.sys.Clock.now())?
while bus.next_event(.None)? is .Some(event) {
    if event is .Call { message: call } {
        let sum = (call.body[0].as_u64() ?? 0) + (call.body[1].as_u64() ?? 0)
        bus.link.reply(call, [dbus.Value.Uint32((sum % 4294967296).to_u32())], [])?
    }
}
```

A call reaches you only when its arguments have the types in `takes`, so `call.body[0]` is safe here.

- [`example/main.blood`](example/main.blood) is complete: it lists the names on your session bus (`make example`).
- [`check/main.blood`](check/main.blood) offers an object with methods, a signal and properties.
- [`io/bus.blood`](io/bus.blood) shows how to drive `dbus.Connection` with a socket, for an event loop of your own.

## What it does not do

- Be a bus. It is only the side of a program that connects to one.
- Reach a bus over TCP. It uses local sockets, and proves who you are with the user number that the kernel vouches for
  (`EXTERNAL`). It has no other authentication.
- Let others write your properties. Offer a method for that.
- Answer `Peer.GetMachineId`, which would have to read a file of the system.
- `ObjectManager`, or the match keys `destination`, `argN` past the first, `argNpath` and `arg0namespace`.
- Generate code from introspection data.

`dbus.io` cannot pass file descriptors or open abstract sockets, because the standard library cannot. `dbus` can do
both with a socket of your own: see `Connection.with_fds` and `socket_names`.

## Checks

`make check` runs the lints and the tests, and refuses I/O in `dbus`. `make fuzz` gives hostile bytes to everything that
reads what a bus sends. `make bus` starts a bus of its own and has `gdbus`, `busctl` and `dbus-send` use an object of
ours. It checks empty and binary byte arrays, method errors, signals and properties,
including the state after a rejected call. `make installed` runs the example with the published version and the commands above.

Written from the [D-Bus specification](https://dbus.freedesktop.org/doc/dbus-specification.html).

Blood is pre-alpha and changes between releases. Tested with 0.0.21 and 0.0.23 on Linux (x86-64), and nobody outside
this project has reviewed this code.

For quick reruns, use `make test-cached TEST_DB="$HOME/.cache/blood$PWD/tests"`.
Keep this database private to one trusted checkout at a stable path.
Blood can reuse passing results for unchanged tests. `make check` runs the full suite.

## Try another compiler

From the repository root, run the checks and [example](example/main.blood)
with a specific Blood executable. Use an absolute path to the unpacked compiler.

```sh
make compat BLOOD=/path/to/blood
```

The target prints the compiler version, ignores workspace toolchain pins for this
run and reruns the tests without cached verdicts.
Run on Linux with dbus-run-session installed. The example runs on a private session bus.

## License

MIT, see [LICENSE](LICENSE).
