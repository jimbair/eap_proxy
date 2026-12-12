"""Minimal syslog daemon for the end-to-end test: append each message sent to
a Unix socket (/dev/log) to a file. Runs on Python 2.7.

usage: syslogd.py SOCKET LOGFILE
"""
import socket
import sys

path, logfile = sys.argv[1:]
sock = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
sock.bind(path)
out = open(logfile, "a", 0)  # unbuffered, so the test sees each line at once
while True:
    out.write(sock.recv(4096).rstrip("\0\n") + "\n")
