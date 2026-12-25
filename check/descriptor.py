"""Sends a call with a file descriptor to a program that cannot take one, over the bus in
DBUS_SESSION_BUS_ADDRESS, and prints the name of the error that comes back, or `delivered`."""

import os
import socket
import struct
import sys


def field(code, kind, value):
    text = value.encode()
    length = bytes([len(text)]) if kind == "g" else struct.pack("<I", len(text))
    return code, bytes([code, 1]) + kind.encode() + b"\0" + length + text + b"\0"


def message(serial, destination, path, member, signature="", body=b"", fds=0):
    parts = [field(1, "o", path), field(2, "s", destination), field(3, "s", member), field(6, "s", destination)]
    if signature:
        parts.append(field(8, "g", signature))
    if fds:
        parts.append((9, bytes([9, 1]) + b"u\0" + struct.pack("<I", fds)))
    header = b""
    for _, part in parts:
        header += b"\0" * (-len(header) % 8) + part
    start = struct.pack("<cBBBII", b"l", 1, 0, 1, len(body), serial)
    whole = start + struct.pack("<I", len(header)) + header
    return whole + b"\0" * (-len(whole) % 8) + body


def main():
    name, path = sys.argv[1:]
    address = os.environ["DBUS_SESSION_BUS_ADDRESS"].split("path=")[1].split(",")[0]
    bus = socket.socket(socket.AF_UNIX)
    bus.settimeout(5)
    bus.connect(address)
    bus.sendall(b"\0AUTH EXTERNAL " + str(os.getuid()).encode().hex().encode() + b"\r\n")
    assert bus.recv(4096).startswith(b"OK ")
    bus.sendall(b"NEGOTIATE_UNIX_FD\r\n")
    assert bus.recv(4096).startswith(b"AGREE_UNIX_FD")
    bus.sendall(b"BEGIN\r\n" + message(1, "org.freedesktop.DBus", "/org/freedesktop/DBus", "Hello"))
    seen = b""
    # The answer to Hello, and the signal that says the name is ours.
    while seen.count(b"NameAcquired") < 1:
        seen += bus.recv(4096)
    call = message(2, name, path, "Take", "h", struct.pack("<I", 0), fds=1)
    socket.send_fds(bus, [call], [0])
    answer = b""
    while b"org.freedesktop.DBus.Error." not in answer:
        try:
            piece = bus.recv(4096)
        except TimeoutError:
            piece = b""
        if not piece:
            print("delivered")
            return
        answer += piece
    print(answer[answer.index(b"org.freedesktop.DBus.Error.") :].split(b"\0")[0].decode())


main()
