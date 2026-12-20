"""Send test traffic over a specific physical interface. Used only by p2-0.zsh."""
import socket
import sys

mode, address, port, interface = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
v6 = ":" in address
s = socket.socket(socket.AF_INET6 if v6 else socket.AF_INET,
                  socket.SOCK_DGRAM if mode == "udp" else socket.SOCK_STREAM)
# IP_BOUND_IF and IPV6_BOUND_IF bind the socket to the physical interface instead of the TUN route.
s.setsockopt(socket.IPPROTO_IPV6 if v6 else socket.IPPROTO_IP, 125 if v6 else 25,
             socket.if_nametoindex(interface))
s.settimeout(3)
try:
    s.connect((address, port))
    if mode == "udp":
        s.send(b"claude-guard-test")
    elif mode == "held":
        print("READY", flush=True)
        sys.stdin.readline()
        s.send(b"HEAD / HTTP/1.0\r\n\r\n")
        print("REPLY" if s.recv(1) else "CLOSED", flush=True)
except OSError as error:
    print(f"ERROR {error}", flush=True)
