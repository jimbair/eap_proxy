"""Send an EAPOL frame from one interface and check whether it arrives,
unchanged, on another.

usage: eapol.py FRAME SEND_IF RECV_IF relayed|dropped

FRAME is a key of FRAMES. Exits 0 if the frame was relayed or dropped as
expected, else 1. Like eap_proxy, it runs on Python 2.7.
"""
import select
import socket
import struct
import sys
import time

ETH_P_PAE = 0x888E
PACKET_OUTGOING = 4  # pkttype of a frame this host sent
EAP_MULTICAST = "\x01\x80\xc2\x00\x00\x03"
SRC_MAC = "\x02\x00\x00\x00\x00\x01"  # eap_proxy doesn't look at it

# EAPOL packet type and body of each frame
FRAMES = {
    "start": (1, ""),
    "logoff": (2, ""),
    "request": (0, struct.pack("!BBHB", 1, 7, 5, 1)),  # EAP-Request/Identity
    "success": (0, struct.pack("!BBH", 3, 7, 4)),  # EAP-Success
    "truncated": (0, "\x03\x07"),  # too short for the 4-byte EAP header
}


def build(name):
    ptype, body = FRAMES[name]
    header = EAP_MULTICAST + SRC_MAC + struct.pack(
        "!HBBH", ETH_P_PAE, 1, ptype, len(body)
    )
    return (header + body).ljust(60, "\0")  # padded like a real NIC would


def main():
    name, send_if, recv_if, expect = sys.argv[1:]
    rx = socket.socket(socket.AF_PACKET, socket.SOCK_RAW, socket.htons(ETH_P_PAE))
    rx.bind((recv_if, 0))
    tx = socket.socket(socket.AF_PACKET, socket.SOCK_RAW)
    tx.bind((send_if, 0))
    frame = build(name)
    tx.send(frame)
    # A router frame can wait a second on eap_proxy's WAN ping.
    deadline = time.time() + (5 if expect == "relayed" else 3)
    relayed = False
    while not relayed:
        left = deadline - time.time()
        if left <= 0 or not select.select([rx], [], [], left)[0]:
            break
        data, addr = rx.recvfrom(2048)
        relayed = addr[2] != PACKET_OUTGOING and data == frame
    if relayed != (expect == "relayed"):
        sys.stderr.write(
            "     %s from %s was %s to %s\n"
            % (name, send_if, "relayed" if relayed else "not relayed", recv_if)
        )
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
