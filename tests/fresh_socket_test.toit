// Copyright 2026 Ekorau LLC.
// Regression test for davidg238/tftp#5: the client must use a FRESH UDP
// socket (a distinct local port) for each transfer, so a stale datagram
// aimed at a prior transfer's local port cannot poison the next transfer
// (the RFC 1350 §4 "Unknown transfer ID" race). The server records the
// client's source port on every transfer; with one socket per transfer
// those ports are all distinct.
import expect show *
import host.directory
import host.file
import tftp show FilesystemStorage Peer TFTPClient TFTPServer UdpPeer

PORT ::= 6970
ROOT ::= "/tmp/tftp-fresh-socket"

class PortRecordingStorage extends FilesystemStorage:
  client-ports/List := []

  constructor --root/string --allow-overwrite/bool=false:
    super --root=root --allow-overwrite=allow-overwrite

  on-transfer-complete --op/int --resource/string --peer/Peer --bytes/int --ok/bool -> none:
    client-ports.add (peer as UdpPeer).socket-address.port

main:
  if not file.is-directory ROOT: directory.mkdir --recursive ROOT
  storage := PortRecordingStorage --root=ROOT --allow-overwrite
  server := TFTPServer --storage=storage --port=PORT
  server-task := task:: server.start
  sleep --ms=200  // Let the listen socket bind.
  try:
    client := TFTPClient --host="127.0.0.1"
    client.port = PORT
    client.open
    try:
      // Three sequential transfers over a single open client.
      client.write-bytes #[1, 2, 3] --filename="a.bin"
      client.read-bytes "a.bin"
      client.read-bytes "a.bin"
    finally:
      client.close

    // on-transfer-complete fires in the server's per-transfer task, so the
    // last event may land just after the client returns; wait briefly for it.
    deadline := Time.monotonic-us + 2_000_000
    while storage.client-ports.size < 3 and Time.monotonic-us < deadline:
      sleep --ms=10
    print "client source ports: $storage.client-ports"
    expect-equals 3 storage.client-ports.size
    // Each transfer must come from its own ephemeral local port.
    distinct := Set
    distinct.add-all storage.client-ports
    expect-equals storage.client-ports.size distinct.size
    print "FRESH SOCKET PER TRANSFER OK"
  finally:
    server.stop
    server-task.cancel
